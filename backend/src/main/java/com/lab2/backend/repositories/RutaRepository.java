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
import java.util.List;
import java.util.Optional;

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
                ), elementos AS (
                    SELECT 0 AS orden, 0::bigint AS elemento_id, r.trayectoria AS geom,
                        jsonb_build_object('tipo', 'ruta', 'rutaId', r.id) AS propiedades
                    FROM ruta_visible r WHERE r.trayectoria IS NOT NULL
                    UNION ALL
                    SELECT 1, 0::bigint, u.posicion,
                        jsonb_build_object('tipo', 'vehiculo', 'registradaEn', u.registrada_en) FROM ultima u
                    UNION ALL
                    SELECT 2, p.id, p.destino,
                        jsonb_build_object('tipo', 'entrega', 'paqueteId', p.id, 'codigo', p.codigo,
                            'distanciaMetros', round(ST_Distance(u.posicion::geography, p.destino::geography)::numeric, 2))
                    FROM ruta_visible r JOIN ruta_paquete rp ON rp.ruta_id = r.id
                    JOIN paquete p ON p.id = rp.paquete_id LEFT JOIN ultima u ON true
                    WHERE rp.resultado = 'Pendiente'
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
