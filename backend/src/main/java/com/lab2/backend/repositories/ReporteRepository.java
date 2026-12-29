package com.lab2.backend.repositories;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

@Repository
public class ReporteRepository {
    private final JdbcTemplate jdbc;

    public ReporteRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public void actualizar() {
        jdbc.execute("REFRESH MATERIALIZED VIEW CONCURRENTLY entregas_fallidas_por_comuna");
    }

    public String entregasFallidas() {
        return jdbc.queryForObject("""
                SELECT jsonb_build_object(
                    'type', 'FeatureCollection',
                    'actualizadoEn', max(actualizado_en),
                    'sinComuna', max(intentos_fallidos) FILTER (WHERE comuna_id IS NULL),
                    'features', coalesce(jsonb_agg(jsonb_build_object(
                        'type', 'Feature',
                        'geometry', ST_AsGeoJSON(ST_ForcePolygonCCW(limite))::jsonb,
                        'properties', jsonb_build_object(
                            'comunaId', comuna_id, 'nombre', nombre, 'intentosFallidos', intentos_fallidos)
                    ) ORDER BY comuna_id) FILTER (WHERE comuna_id IS NOT NULL), '[]'::jsonb)
                )::text
                FROM entregas_fallidas_por_comuna
                """, String.class);
    }
}
