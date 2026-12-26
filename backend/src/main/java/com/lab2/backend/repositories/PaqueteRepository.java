package com.lab2.backend.repositories;

import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.CrearPaqueteRequest;
import com.lab2.backend.dto.PuntoGeoJson;
import com.lab2.backend.model.EventoSeguimiento;
import com.lab2.backend.model.Paquete;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.stereotype.Repository;

import java.time.OffsetDateTime;
import java.util.List;
import java.util.Optional;

@Repository
public class PaqueteRepository {
    private final JdbcTemplate jdbc;

    private static final String COLUMNAS = """
            SELECT p.id, p.codigo, p.estado, p.peso, p.volumen, p.direccion_destino,
                   ST_X(p.destino) AS longitud, ST_Y(p.destino) AS latitud,
                   p.fecha_compromiso, p.cliente_id, p.centro_id
            FROM paquete p
            """;

    private static final String VISIBILIDAD = """
            WHERE (? = 'despachador' OR (? = 'cliente' AND p.cliente_id = ?)
               OR (? = 'repartidor' AND EXISTS (
                   SELECT 1 FROM ruta_paquete rp
                   JOIN ruta r ON r.id = rp.ruta_id
                   JOIN repartidor d ON d.id = r.repartidor_id
                   WHERE rp.paquete_id = p.id AND d.usuario_id = ?
                     AND rp.resultado = 'Pendiente' AND r.estado <> 'Finalizada')))
            """;

    private static final RowMapper<Paquete> MAPA = (rs, fila) -> new Paquete(
            rs.getLong("id"), rs.getString("codigo"), rs.getString("estado"),
            rs.getBigDecimal("peso"), rs.getBigDecimal("volumen"), rs.getString("direccion_destino"),
            PuntoGeoJson.de(rs.getDouble("longitud"), rs.getDouble("latitud")),
            rs.getObject("fecha_compromiso", OffsetDateTime.class),
            rs.getLong("cliente_id"), rs.getLong("centro_id"));

    public PaqueteRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public long crear(long clienteId, CrearPaqueteRequest solicitud) {
        // El procedimiento elige el centro y registra el primer evento en la misma transacción.
        Long id = jdbc.queryForObject("CALL crear_envio(?, ?, ?, ?, ?, ?, ?, NULL)",
                Long.class, clienteId, solicitud.direccionDestino().trim(), solicitud.destino().longitud(),
                solicitud.destino().latitud(), solicitud.peso(), solicitud.volumen(), solicitud.fechaCompromiso());
        if (id == null) {
            throw new IllegalStateException("El procedimiento no devolvió el ID del envío");
        }
        return id;
    }

    public List<Paquete> listar(AuthUser actor, int limite, long desplazamiento) {
        return jdbc.query(COLUMNAS + VISIBILIDAD + " ORDER BY p.id DESC LIMIT ? OFFSET ?", MAPA,
                actor.rol(), actor.rol(), actor.id(), actor.rol(), actor.id(), limite, desplazamiento);
    }

    public Optional<Paquete> buscar(long id, AuthUser actor) {
        return jdbc.query(COLUMNAS + VISIBILIDAD + " AND p.id = ?", MAPA,
                actor.rol(), actor.rol(), actor.id(), actor.rol(), actor.id(), id).stream().findFirst();
    }

    public List<EventoSeguimiento> eventos(long id) {
        return jdbc.query("""
                SELECT id, paquete_id, estado, descripcion, fecha FROM evento_seguimiento
                WHERE paquete_id = ? ORDER BY fecha, id
                """, (rs, fila) -> new EventoSeguimiento(rs.getLong("id"), rs.getLong("paquete_id"),
                rs.getString("estado"), rs.getString("descripcion"), rs.getObject("fecha", OffsetDateTime.class)), id);
    }
}
