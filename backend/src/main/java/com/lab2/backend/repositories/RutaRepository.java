package com.lab2.backend.repositories;

import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.PuntoGeoJson;
import com.lab2.backend.dto.RegistrarIntentoRequest;
import com.lab2.backend.model.IntentoEntrega;
import com.lab2.backend.model.PosicionVehiculo;
import com.lab2.backend.model.Ruta;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.stereotype.Repository;

import java.math.BigDecimal;
import java.time.OffsetDateTime;
import java.util.Arrays;
import java.util.List;
import java.util.Optional;
import java.util.stream.Collectors;

@Repository
public class RutaRepository {
    private final JdbcTemplate jdbc;

    private static final String RUTAS_VISIBLES = """
            SELECT r.id, r.centro_id, r.repartidor_id, r.vehiculo_id, r.estado, r.fecha
            FROM ruta r JOIN repartidor d ON d.id = r.repartidor_id
            WHERE (? = 'despachador' OR (? = 'repartidor' AND d.usuario_id = ?))
            """;

    private static final RowMapper<Ruta> MAPA = (rs, fila) -> new Ruta(rs.getLong("id"),
            rs.getLong("centro_id"), rs.getLong("repartidor_id"), rs.getLong("vehiculo_id"),
            rs.getString("estado"), rs.getObject("fecha", OffsetDateTime.class));

    public RutaRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public List<Ruta> listar(AuthUser actor) {
        return jdbc.query(RUTAS_VISIBLES + " ORDER BY r.fecha DESC, r.id DESC", MAPA,
                actor.rol(), actor.rol(), actor.id());
    }

    public Optional<Ruta> buscarParaActualizar(long id, AuthUser actor) {
        return jdbc.query(RUTAS_VISIBLES + " AND r.id = ? FOR UPDATE OF r", MAPA,
                actor.rol(), actor.rol(), actor.id(), id).stream().findFirst();
    }

    public Optional<String> buscarResultadoAsignacionParaActualizar(long rutaId, long paqueteId) {
        return jdbc.query("""
                SELECT resultado FROM ruta_paquete
                WHERE ruta_id = ? AND paquete_id = ?
                FOR UPDATE
                """, (rs, fila) -> rs.getString("resultado"), rutaId, paqueteId).stream().findFirst();
    }

    public IntentoEntrega registrarIntento(long rutaId, long paqueteId, RegistrarIntentoRequest solicitud) {
        boolean entregado = "Entregado".equals(solicitud.resultado());
        String estadoPaquete = entregado ? "Entregado" : "Reprogramado";
        String motivo = entregado ? null : solicitud.motivo().trim();
        String descripcionEvento = entregado
                ? "Entrega confirmada con verificación GPS"
                : "Intento de entrega fallido: " + motivo;

        IntentoEntrega intento = jdbc.queryForObject("""
                UPDATE ruta_paquete rp
                SET resultado = ?,
                    fecha_resultado = clock_timestamp(),
                    posicion_intento = ST_SetSRID(ST_MakePoint(?, ?), 4326),
                    motivo_fallo = ?
                FROM paquete p
                WHERE rp.ruta_id = ? AND rp.paquete_id = ? AND rp.resultado = 'Pendiente'
                  AND p.id = rp.paquete_id
                RETURNING rp.ruta_id, rp.paquete_id, rp.resultado, rp.fecha_resultado,
                          ST_X(rp.posicion_intento) AS longitud, ST_Y(rp.posicion_intento) AS latitud,
                          round(ST_Distance(rp.posicion_intento::geography, p.destino::geography)::numeric, 2) AS distancia_metros,
                          rp.motivo_fallo
                """, (rs, fila) -> {
            BigDecimal distancia = rs.getBigDecimal("distancia_metros");
            return new IntentoEntrega(
                    rs.getLong("ruta_id"),
                    rs.getLong("paquete_id"),
                    rs.getString("resultado"),
                    estadoPaquete,
                    PuntoGeoJson.de(rs.getDouble("longitud"), rs.getDouble("latitud")),
                    distancia == null ? null : distancia.doubleValue(),
                    rs.getString("motivo_fallo"),
                    rs.getObject("fecha_resultado", OffsetDateTime.class));
        }, solicitud.resultado(), solicitud.posicion().longitud(), solicitud.posicion().latitud(),
                motivo, rutaId, paqueteId);

        jdbc.update("UPDATE paquete SET estado = ? WHERE id = ?", estadoPaquete, paqueteId);
        jdbc.update("""
                INSERT INTO posicion_vehiculo(ruta_id, posicion)
                VALUES (?, ST_SetSRID(ST_MakePoint(?, ?), 4326))
                """, rutaId, solicitud.posicion().longitud(), solicitud.posicion().latitud());
        jdbc.update("""
                INSERT INTO evento_seguimiento(paquete_id, estado, descripcion)
                VALUES (?, ?, ?)
                """, paqueteId, estadoPaquete, descripcionEvento);
        return intento;
    }

    public PosicionVehiculo registrarPosicion(long rutaId, PuntoGeoJson punto) {
        return jdbc.queryForObject("""
                INSERT INTO posicion_vehiculo(ruta_id, posicion)
                VALUES (?, ST_SetSRID(ST_MakePoint(?, ?), 4326))
                RETURNING id, ruta_id, ST_X(posicion) AS longitud, ST_Y(posicion) AS latitud, registrada_en
                """, (rs, fila) -> new PosicionVehiculo(rs.getLong("id"), rs.getLong("ruta_id"),
                PuntoGeoJson.de(rs.getDouble("longitud"), rs.getDouble("latitud")),
                rs.getObject("registrada_en", OffsetDateTime.class)), rutaId, punto.longitud(), punto.latitud());
    }

    public String planificar(long centroId) {
        // The procedure returns the new route ids and how many packages did not fit.
        Planificacion plan = jdbc.queryForObject("CALL planificar_rutas(?, NULL, NULL)", (rs, fila) ->
                new Planificacion(Arrays.stream((Object[]) rs.getArray("p_rutas").getArray())
                        .map(String::valueOf).collect(Collectors.joining(",")),
                        rs.getInt("p_sin_asignar")), centroId);
        return jdbc.queryForObject("""
                WITH nuevas AS (
                    SELECT r.*, v.patente, u.nombre AS repartidor
                    FROM ruta r
                    JOIN vehiculo v ON v.id = r.vehiculo_id
                    JOIN repartidor d ON d.id = r.repartidor_id
                    JOIN usuario u ON u.id = d.usuario_id
                    WHERE r.id = ANY(string_to_array(?, ',')::bigint[])
                ), elementos AS (
                    SELECT n.id AS ruta_id, 0 AS orden, n.trayectoria AS geom,
                        jsonb_build_object('tipo', 'ruta', 'rutaId', n.id, 'vehiculoId', n.vehiculo_id,
                            'patente', n.patente, 'repartidor', n.repartidor,
                            'paquetes', count(rp.paquete_id), 'pesoKg', sum(p.peso),
                            'longitudMetros', round(ST_Length(n.trayectoria::geography)::numeric, 2)) AS propiedades
                    FROM nuevas n
                    JOIN ruta_paquete rp ON rp.ruta_id = n.id
                    JOIN paquete p ON p.id = rp.paquete_id
                    GROUP BY n.id, n.trayectoria, n.vehiculo_id, n.patente, n.repartidor
                    UNION ALL
                    SELECT rp.ruta_id, rp.orden, p.destino,
                        jsonb_build_object('tipo', 'entrega', 'rutaId', rp.ruta_id, 'orden', rp.orden,
                            'paqueteId', p.id, 'codigo', p.codigo)
                    FROM nuevas n JOIN ruta_paquete rp ON rp.ruta_id = n.id JOIN paquete p ON p.id = rp.paquete_id
                )
                SELECT jsonb_build_object('type', 'FeatureCollection', 'sinAsignar', ?::int,
                    'features', COALESCE(jsonb_agg(jsonb_build_object('type', 'Feature',
                        'geometry', ST_AsGeoJSON(geom)::jsonb, 'properties', propiedades)
                        ORDER BY ruta_id, orden), '[]'::jsonb))::text
                FROM elementos
                """, String.class, plan.rutas(), plan.sinAsignar());
    }

    private record Planificacion(String rutas, int sinAsignar) { }

    public void iniciar(long rutaId) {
        jdbc.update("CALL iniciar_ruta(?)", rutaId);
    }

    public Optional<String> seguimiento(long id, AuthUser actor) {
        // Una sola consulta para obtener una instantánea coherente de la ruta, GPS y entregas pendientes.
        return jdbc.query("""
                WITH ruta_visible AS (
                    SELECT r.* FROM ruta r JOIN repartidor d ON d.id = r.repartidor_id
                    WHERE r.id = ? AND (? = 'despachador' OR (? = 'repartidor' AND d.usuario_id = ?))
                ), ultima AS (
                    SELECT pv.posicion, pv.registrada_en FROM posicion_vehiculo pv
                    JOIN ruta_visible r ON r.id = pv.ruta_id
                    ORDER BY pv.registrada_en DESC, pv.id DESC LIMIT 1
                ), pendientes AS (
                    SELECT p.id, p.codigo, p.direccion_destino, p.destino, rp.orden
                    FROM ruta_visible r JOIN ruta_paquete rp ON rp.ruta_id = r.id
                    JOIN paquete p ON p.id = rp.paquete_id
                    WHERE rp.resultado = 'Pendiente'
                ), tramos AS (
                    -- Each leg goes from the previous stop (the vehicle for the first one) to the next.
                    SELECT q.id, ST_Distance(COALESCE(lag(q.destino) OVER w, u.posicion)::geography,
                                             q.destino::geography) AS metros, q.orden
                    FROM pendientes q JOIN ultima u ON true
                    WINDOW w AS (ORDER BY q.orden, q.id)
                ), recorrido AS (
                    SELECT id, sum(metros) OVER (ORDER BY orden, id) AS metros FROM tramos
                ), elementos AS (
                    SELECT 0 AS orden, 0::bigint AS elemento_id, r.trayectoria AS geom,
                        jsonb_build_object('tipo', 'ruta', 'rutaId', r.id) AS propiedades
                    FROM ruta_visible r WHERE r.trayectoria IS NOT NULL
                    UNION ALL
                    SELECT 1, 0::bigint,
                        ST_MakeLine(u.posicion, ST_MakeLine(q.destino ORDER BY q.orden, q.id)),
                        jsonb_build_object('tipo', 'restante')
                    FROM ultima u JOIN pendientes q ON true
                    GROUP BY u.posicion
                    UNION ALL
                    SELECT 2, 0::bigint, u.posicion,
                        jsonb_build_object('tipo', 'vehiculo', 'registradaEn', u.registrada_en) FROM ultima u
                    UNION ALL
                    SELECT 3, COALESCE(q.orden, 0)::bigint * 1000000 + q.id, q.destino,
                        jsonb_build_object('tipo', 'entrega', 'paqueteId', q.id, 'codigo', q.codigo, 'direccion', q.direccion_destino, 'orden', q.orden,
                            'distanciaMetros', round(ST_Distance(u.posicion::geography, q.destino::geography)::numeric, 2),
                            'distanciaRecorridoMetros', round(t.metros::numeric, 2))
                    FROM pendientes q LEFT JOIN ultima u ON true LEFT JOIN recorrido t ON t.id = q.id
                )
                SELECT jsonb_build_object('type', 'FeatureCollection',
                    'rutaId', r.id, 'vehiculoId', r.vehiculo_id, 'estado', r.estado,
                    'ultimaPosicionEn', (SELECT registrada_en FROM ultima),
                    'features', COALESCE((SELECT jsonb_agg(jsonb_build_object('type', 'Feature',
                        'geometry', ST_AsGeoJSON(geom)::jsonb, 'properties', propiedades)
                        ORDER BY orden, elemento_id) FROM elementos), '[]'::jsonb))::text AS mapa
                FROM ruta_visible r
                """, (rs, fila) -> rs.getString("mapa"), id, actor.rol(), actor.rol(), actor.id())
                .stream().findFirst();
    }
}
