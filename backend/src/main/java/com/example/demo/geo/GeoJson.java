package com.example.demo.geo;

import java.util.List;
import java.util.Map;

/**
 * GeoJSON helpers shared by every spatial endpoint (RFC 7946).
 * <p>
 * Output is built in SQL (see {@link #featureCollection(String)}) and returned as raw JSON text with
 * {@link #MEDIA_TYPE}. Input points are validated here and handed to PostGIS with {@link #GEOM_FROM_GEOJSON}.
 * Coordinates are ALWAYS [lng, lat] (x, y), never [lat, lng].
 */
public final class GeoJson {

    /** RFC 7946 media type. Leaflet/react-leaflet consume it as plain JSON. */
    public static final String MEDIA_TYPE = "application/geo+json";

    /** SQL fragment for repositories: one bind parameter holding {@link Punto#toGeoJson()} (a GeoJSON text). */
    public static final String GEOM_FROM_GEOJSON = "ST_SetSRID(ST_GeomFromGeoJSON(?), 4326)";

    /** SRID used by every geometry column. Meters are computed with {@code ::geography}. */
    public static final int SRID = 4326;

    private GeoJson() {}

    /**
     * Wraps a query that returns the columns {@code geom} (geometry) and {@code props} (json/jsonb) into one
     * statement that yields a FeatureCollection as text. Rows with a NULL geom must be filtered by the caller.
     * Coordinates are rounded to 6 decimals (~0.1 m). Order the inner query yourself; the result is
     * {@code {"type":"FeatureCollection","features":[]}} when it returns no rows.
     * <p>
     * The inner SQL must be a constant written in code (never built from user input); pass user data as bind args.
     */
    public static String featureCollection(String innerSelect) {
        return "SELECT json_build_object('type', 'FeatureCollection', 'features', coalesce(json_agg("
                + "json_build_object('type', 'Feature', 'geometry', ST_AsGeoJSON(f.geom, 6)::json, "
                + "'properties', f.props)), '[]'::json))::text FROM (" + innerSelect + ") f";
    }

    /** A validated WGS84 point. */
    public record Punto(double lng, double lat) {

        /** GeoJSON text for {@link #GEOM_FROM_GEOJSON}. Finite doubles only, so the output is valid JSON. */
        public String toGeoJson() {
            return "{\"type\":\"Point\",\"coordinates\":[" + lng + "," + lat + "]}";
        }
    }

    /**
     * Validates a GeoJSON Point request body ({@code {"type":"Point","coordinates":[lng,lat]}}), as parsed by Jackson
     * into a Map. Rejects a wrong type, anything but exactly two coordinates (no altitude), non-numeric or
     * non-finite values, lng outside [-180, 180] and lat outside [-90, 90].
     *
     * @throws IllegalArgumentException with a Spanish message; ApiExceptionHandler maps it to HTTP 400
     */
    public static Punto parsePoint(Object body) {
        if (!(body instanceof Map<?, ?> geo)) {
            throw new IllegalArgumentException("Ubicación inválida: se esperaba un objeto GeoJSON Point");
        }
        if (!"Point".equals(geo.get("type"))) {
            throw new IllegalArgumentException("Ubicación inválida: el tipo debe ser Point");
        }
        if (!(geo.get("coordinates") instanceof List<?> c) || c.size() != 2) {
            throw new IllegalArgumentException("Ubicación inválida: coordinates debe ser [longitud, latitud]");
        }
        double lng = number(c.get(0), "longitud");
        double lat = number(c.get(1), "latitud");
        if (lng < -180 || lng > 180) {
            throw new IllegalArgumentException("Ubicación inválida: la longitud debe estar entre -180 y 180");
        }
        if (lat < -90 || lat > 90) {
            throw new IllegalArgumentException("Ubicación inválida: la latitud debe estar entre -90 y 90");
        }
        return new Punto(lng, lat);
    }

    private static double number(Object value, String name) {
        if (!(value instanceof Number n) || !Double.isFinite(n.doubleValue())) {
            throw new IllegalArgumentException("Ubicación inválida: la " + name + " debe ser un número finito");
        }
        return n.doubleValue();
    }
}
