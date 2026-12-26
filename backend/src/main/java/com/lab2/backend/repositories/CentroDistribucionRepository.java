package com.lab2.backend.repositories;

import com.lab2.backend.dto.PuntoGeoJson;
import com.lab2.backend.model.CentroDistribucion;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.util.List;

@Repository
public class CentroDistribucionRepository {
    private final JdbcTemplate jdbc;

    public CentroDistribucionRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public List<CentroDistribucion> listar() {
        return jdbc.query("""
                SELECT id, nombre, direccion, ciudad, ST_X(ubicacion) AS longitud, ST_Y(ubicacion) AS latitud
                FROM centro_distribucion ORDER BY id
                """, (rs, fila) -> new CentroDistribucion(rs.getLong("id"), rs.getString("nombre"),
                rs.getString("direccion"), rs.getString("ciudad"),
                PuntoGeoJson.de(rs.getDouble("longitud"), rs.getDouble("latitud"))));
    }

    public String mapa() {
        return jdbc.queryForObject("""
                WITH geometrias AS (
                    SELECT id, nombre, 'centro' AS tipo, ubicacion AS geom FROM centro_distribucion
                    UNION ALL
                    SELECT id, nombre, 'cobertura' AS tipo, cobertura AS geom FROM centro_distribucion
                )
                SELECT jsonb_build_object('type', 'FeatureCollection', 'features',
                    COALESCE(jsonb_agg(jsonb_build_object('type', 'Feature',
                        'geometry', ST_AsGeoJSON(geom)::jsonb,
                        'properties', jsonb_build_object('centroId', id, 'nombre', nombre, 'tipo', tipo))
                        ORDER BY id, tipo), '[]'::jsonb))::text
                FROM geometrias
                """, String.class);
    }
}
