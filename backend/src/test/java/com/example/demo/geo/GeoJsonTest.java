package com.example.demo.geo;

import org.junit.jupiter.api.Test;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.*;

class GeoJsonTest {

    private static Map<String, Object> point(Object... coordinates) {
        return Map.of("type", "Point", "coordinates", java.util.Arrays.asList(coordinates));
    }

    @Test
    void acceptsValidPointInLngLatOrder() {
        var p = GeoJson.parsePoint(point(-70.6483, -33.4569));
        assertEquals(-70.6483, p.lng());
        assertEquals(-33.4569, p.lat());
        assertEquals("{\"type\":\"Point\",\"coordinates\":[-70.6483,-33.4569]}", p.toGeoJson());
    }

    @Test
    void acceptsBoundaryValuesAndIntegers() {
        assertDoesNotThrow(() -> GeoJson.parsePoint(point(180, 90)));
        assertDoesNotThrow(() -> GeoJson.parsePoint(point(-180, -90)));
    }

    @Test
    void rejectsWrongShapeOrType() {
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(null));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint("Point"));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(
                Map.of("type", "LineString", "coordinates", List.of(1, 2))));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(Map.of("type", "Point")));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(
                Map.of("type", "Point", "coordinates", "1,2")));
    }

    @Test
    void rejectsWrongArity() {
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(-70.6)));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(-70.6, -33.4, 500)));
    }

    @Test
    void rejectsNonNumericAndNonFiniteCoordinates() {
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point("-70.6", -33.4)));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(-70.6, null)));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(Double.NaN, -33.4)));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(-70.6, Double.POSITIVE_INFINITY)));
    }

    @Test
    void rejectsOutOfRangeCoordinates() {
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(180.1, 0)));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(-180.1, 0)));
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(0, 90.1)));
        // [lat, lng] swapped for Santiago is still in range; only values beyond 90 in the lat slot are detectable.
        assertThrows(IllegalArgumentException.class, () -> GeoJson.parsePoint(point(-33.4, -120)));
    }

    @Test
    void featureCollectionSqlWrapsInnerQuery() {
        String sql = GeoJson.featureCollection("SELECT geom, props FROM t");
        assertTrue(sql.contains("ST_AsGeoJSON(f.geom, 6)"));
        assertTrue(sql.endsWith("FROM (SELECT geom, props FROM t) f"));
    }
}
