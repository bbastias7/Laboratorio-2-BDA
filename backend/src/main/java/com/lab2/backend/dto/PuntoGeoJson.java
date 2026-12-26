package com.lab2.backend.dto;

import com.fasterxml.jackson.annotation.JsonIgnore;
import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

import java.util.List;

public record PuntoGeoJson(
        @NotNull @Pattern(regexp = "Point") String type,
        @NotNull @Size(min = 2, max = 2) List<@NotNull Double> coordinates) {

    @AssertTrue(message = "Las coordenadas deben ser [longitud, latitud] válidas en WGS84")
    @JsonIgnore
    public boolean isCoordenadasValidas() {
        if (coordinates == null || coordinates.size() != 2
                || coordinates.get(0) == null || coordinates.get(1) == null) {
            return false;
        }
        double longitud = coordinates.get(0);
        double latitud = coordinates.get(1);
        return Double.isFinite(longitud) && Double.isFinite(latitud)
                && longitud >= -180 && longitud <= 180 && latitud >= -90 && latitud <= 90;
    }

    public static PuntoGeoJson de(double longitud, double latitud) {
        return new PuntoGeoJson("Point", List.of(longitud, latitud));
    }

    public double longitud() {
        return coordinates.get(0);
    }

    public double latitud() {
        return coordinates.get(1);
    }
}
