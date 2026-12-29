package com.example.demo.repositories;

import com.example.demo.dto.Pagina;
import com.example.demo.entities.RutaEntity;
import com.example.demo.geo.GeoJson;
import lombok.RequiredArgsConstructor;
import org.springframework.dao.EmptyResultDataAccessException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.stereotype.Repository;

import java.time.LocalDateTime;
import java.util.List;
import java.util.Optional;

@Repository
@RequiredArgsConstructor
public class RutaRepository {
    private final JdbcTemplate jdbcTemplate;
    private final RowMapper<RutaEntity> rutaEntityRowMapper = (rs, rowNum) -> new RutaEntity(
            rs.getInt("id"),
            rs.getInt("centro_id"),
            rs.getInt("repartidor_id"),
            rs.getInt("vehiculo_id"),
            rs.getObject("fecha", LocalDateTime.class)
    );

    private static final String RUTA_SELECT = "SELECT id, centro_id, repartidor_id, vehiculo_id, fecha FROM ruta";

    public List<RutaEntity> findAll() {
        return jdbcTemplate.query(RUTA_SELECT, rutaEntityRowMapper);
    }

    /** Filters: centroId, repartidorId. {@code usuarioRepartidor} (when not null) restricts to that courier's routes. */
    public Pagina<RutaEntity> findPage(Integer usuarioRepartidor, Integer centroId, Integer repartidorId,
                                       Integer page, Integer size) {
        String sql = RUTA_SELECT + " WHERE TRUE";
        List<Object> args = new java.util.ArrayList<>();
        if (usuarioRepartidor != null) {
            sql += " AND repartidor_id IN (SELECT id FROM repartidor WHERE usuario_id = ?)";
            args.add(usuarioRepartidor);
        }
        if (centroId != null) { sql += " AND centro_id = ?"; args.add(centroId); }
        if (repartidorId != null) { sql += " AND repartidor_id = ?"; args.add(repartidorId); }
        String orden = usuarioRepartidor != null ? "fecha DESC, id DESC" : "id";
        return Consulta.listar(jdbcTemplate, sql, args, orden, rutaEntityRowMapper, page, size);
    }

    public Optional<RutaEntity> findById(Integer id) {
        try {
            return Optional.ofNullable(jdbcTemplate.queryForObject(
                    RUTA_SELECT + " WHERE id = ?", rutaEntityRowMapper, id
            ));
        } catch (EmptyResultDataAccessException e) {
            return Optional.empty();
        }
    }

    public List<RutaEntity> findByRepartidorId(Integer repartidorId) {
        return jdbcTemplate.query(RUTA_SELECT + " WHERE repartidor_id = ? ORDER BY fecha DESC, id DESC",
                rutaEntityRowMapper, repartidorId);
    }

    public List<RutaEntity> findByUsuarioRepartidor(Integer usuarioId) {
        return jdbcTemplate.query(RUTA_SELECT + " WHERE repartidor_id IN (SELECT id FROM repartidor WHERE usuario_id = ?) " +
                "ORDER BY fecha DESC, id DESC", rutaEntityRowMapper, usuarioId);
    }

    /** True when the route belongs to the repartidor whose usuario_id is {@code usuarioId}. */
    public boolean esDeUsuario(Integer rutaId, Integer usuarioId) {
        Boolean ok = jdbcTemplate.queryForObject(
                "SELECT EXISTS (SELECT 1 FROM ruta r JOIN repartidor rep ON rep.id = r.repartidor_id " +
                        "WHERE r.id = ? AND rep.usuario_id = ?)", Boolean.class, rutaId, usuarioId);
        return Boolean.TRUE.equals(ok);
    }

    /** CALL asignar_ruta(..., INOUT p_ruta_id): the INOUT value comes back as a one-row result set. */
    public int asignarRuta(int centroId, int repartidorId, int vehiculoId, LocalDateTime fecha, List<Integer> paqueteIds) {
        Integer id = jdbcTemplate.execute((java.sql.Connection con) -> {
            java.sql.Array ids = con.createArrayOf("integer", paqueteIds.toArray(new Integer[0]));
            try (java.sql.PreparedStatement ps = con.prepareStatement("CALL asignar_ruta(?, ?, ?, ?, ?, ?)")) {
                ps.setInt(1, centroId);
                ps.setInt(2, repartidorId);
                ps.setInt(3, vehiculoId);
                ps.setObject(4, fecha);
                ps.setArray(5, ids);
                ps.setNull(6, java.sql.Types.INTEGER);
                try (java.sql.ResultSet rs = ps.executeQuery()) {
                    rs.next();
                    return rs.getInt(1);
                }
            } finally {
                ids.free();
            }
        });
        if (id == null) {
            throw new IllegalStateException("asignar_ruta no devolvió el ID de la ruta");
        }
        return id;
    }

    public RutaEntity save(RutaEntity rutaEntity) {
        Integer generatedId = jdbcTemplate.queryForObject(
                "INSERT INTO ruta (centro_id, repartidor_id, vehiculo_id, fecha) VALUES (?, ?, ?, ?) RETURNING id",
                Integer.class,
                rutaEntity.getCentroDistId(),
                rutaEntity.getRepartidorId(),
                rutaEntity.getVehiculoId(),
                rutaEntity.getFecha()
        );
        if (generatedId == null) {
            throw new IllegalStateException("La inserción no devolvió el ID de la ruta");
        }
        rutaEntity.setRutaId(generatedId);
        return rutaEntity;
    }

    public int update(RutaEntity rutaEntity) {
        return jdbcTemplate.update(
                "UPDATE ruta SET centro_id = ?, repartidor_id = ?, vehiculo_id = ?, fecha = ? WHERE id = ?",
                rutaEntity.getCentroDistId(),
                rutaEntity.getRepartidorId(),
                rutaEntity.getVehiculoId(),
                rutaEntity.getFecha(),
                rutaEntity.getRutaId()
        );
    }

    public int deleteById(Integer id) {
        return jdbcTemplate.update(
                "DELETE FROM ruta WHERE id = ?",
                id
        );
    }

    /** F3: plans one route per free vehicle; returns the new route ids and the packages left out. */
    public PlanResult planificar(int centroId) {
        return jdbcTemplate.queryForObject("CALL planificar_rutas(?, NULL, NULL)", (rs, i) -> {
            Integer[] ids = (Integer[]) rs.getArray(1).getArray();
            return new PlanResult(List.of(ids), rs.getInt(2));
        }, centroId);
    }

    public record PlanResult(List<Integer> rutas, int sinAsignar) {}

    /** FeatureCollection with the planned routes and their stops. */
    public String geoJsonRutas(List<Integer> ids, int sinAsignar) {
        String lista = ids.stream().map(String::valueOf).collect(java.util.stream.Collectors.joining(","));
        String features = GeoJson.featureCollection("""
                SELECT r.trazado AS geom,
                       jsonb_build_object('tipo', 'ruta', 'rutaId', r.id, 'patente', v.patente,
                           'repartidor', u.nombre, 'distanciaMetros', round(ST_Length(r.trazado::geography)::numeric)) AS props
                  FROM ruta r JOIN vehiculo v ON v.id = r.vehiculo_id
                  JOIN repartidor d ON d.id = r.repartidor_id JOIN usuario u ON u.id = d.usuario_id
                 WHERE r.id = ANY (string_to_array(?, ',')::int[])
                UNION ALL
                SELECT p.ubicacion_destino, jsonb_build_object('tipo', 'parada', 'rutaId', rp.ruta_id,
                           'orden', rp.orden, 'codigo', p.codigo, 'direccion', p.direccion_destino)
                  FROM ruta_paquete rp JOIN paquete p ON p.id = rp.paquete_id
                 WHERE rp.ruta_id = ANY (string_to_array(?, ',')::int[])""");
        String json = jdbcTemplate.queryForObject(features, String.class, lista, lista);
        return "{\"sinAsignar\":" + sinAsignar + "," + json.substring(1);
    }

    /**
     * F4: last vehicle position (or the center), pending stops with their distance in meters and the remaining
     * route as a LineString. Stops follow the planned order.
     */
    public String seguimiento(int rutaId) {
        return jdbcTemplate.queryForObject("""
                WITH origen AS (
                    SELECT coalesce((SELECT pv.ubicacion FROM posicion_vehiculo pv
                                      WHERE pv.vehiculo_id = r.vehiculo_id AND pv.registrada_at >= r.fecha
                                      ORDER BY pv.registrada_at DESC LIMIT 1), c.ubicacion) AS geom
                      FROM ruta r JOIN centro_distribucion c ON c.id = r.centro_id WHERE r.id = ?
                ), parada AS (
                    SELECT p.ubicacion_destino AS geom, p.id, p.codigo, p.direccion_destino,
                           row_number() OVER (ORDER BY rp.orden NULLS LAST, p.id) AS n
                      FROM ruta_paquete rp JOIN paquete p ON p.id = rp.paquete_id
                     WHERE rp.ruta_id = ? AND rp.resultado = 'Pendiente' AND p.ubicacion_destino IS NOT NULL
                ), linea AS (
                    SELECT ST_MakeLine(geom ORDER BY n) AS geom, count(*) AS puntos
                      FROM (SELECT geom, 0 AS n FROM origen UNION ALL SELECT geom, n FROM parada) t
                ), restante AS (
                    SELECT CASE WHEN puntos > 1 THEN geom END AS geom,
                           coalesce(CASE WHEN puntos > 1 THEN round(ST_Length(geom::geography)::numeric) END, 0) AS metros
                      FROM linea
                ), feature AS (
                    SELECT 0 AS k, geom, jsonb_build_object('tipo', 'vehiculo') AS props FROM origen
                    UNION ALL
                    SELECT 1, geom, jsonb_build_object('tipo', 'restante', 'distanciaMetros', metros) FROM restante
                    UNION ALL
                    SELECT 1 + parada.n, parada.geom, jsonb_build_object('tipo', 'parada', 'orden', parada.n,
                               'paqueteId', parada.id, 'codigo', parada.codigo, 'direccion', parada.direccion_destino,
                               'distanciaMetros', round(ST_Distance(parada.geom::geography, origen.geom::geography)::numeric))
                      FROM parada, origen
                )
                SELECT json_build_object('type', 'FeatureCollection',
                           'distanciaRestanteMetros', (SELECT metros FROM restante),
                           'features', coalesce(json_agg(json_build_object('type', 'Feature',
                               'geometry', ST_AsGeoJSON(geom, 6)::json, 'properties', props) ORDER BY k), '[]'::json))::text
                  FROM feature WHERE geom IS NOT NULL""", String.class, rutaId, rutaId);
    }
}
