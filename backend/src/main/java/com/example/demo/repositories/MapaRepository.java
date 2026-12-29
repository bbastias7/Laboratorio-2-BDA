package com.example.demo.repositories;

import com.example.demo.geo.GeoJson;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

/** Base-map layers as GeoJSON text, built by PostGIS (see {@link GeoJson#featureCollection}). */
@Repository
@RequiredArgsConstructor
public class MapaRepository {

    private final JdbcTemplate jdbcTemplate;

    /** One Point per center and one MultiPolygon per coverage; centers without that geometry are skipped. */
    public String centros() {
        return jdbcTemplate.queryForObject(GeoJson.featureCollection("""
                SELECT ubicacion AS geom,
                       jsonb_build_object('id', id, 'nombre', nombre, 'ciudad', ciudad, 'tipo', 'centro') AS props
                FROM centro_distribucion WHERE ubicacion IS NOT NULL
                UNION ALL
                SELECT cobertura, jsonb_build_object('centroId', id, 'nombre', nombre, 'tipo', 'cobertura')
                FROM centro_distribucion WHERE cobertura IS NOT NULL"""), String.class);
    }

    public String comunas() {
        return jdbcTemplate.queryForObject(GeoJson.featureCollection("""
                SELECT geom, jsonb_build_object('id', id, 'nombre', nombre) AS props
                FROM comuna ORDER BY nombre"""), String.class);
    }
}
