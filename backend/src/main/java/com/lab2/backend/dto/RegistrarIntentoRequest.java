package com.lab2.backend.dto;

import com.fasterxml.jackson.annotation.JsonIgnore;
import jakarta.validation.Valid;
import jakarta.validation.constraints.AssertTrue;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.NotNull;
import jakarta.validation.constraints.Pattern;
import jakarta.validation.constraints.Size;

public record RegistrarIntentoRequest(
        @NotBlank @Pattern(regexp = "Entregado|Fallido",
                message = "El resultado debe ser Entregado o Fallido") String resultado,
        @NotNull @Valid PuntoGeoJson posicion,
        @Size(max = 200) @Pattern(regexp = "[^\\x00]*") String motivo) {

    @AssertTrue(message = "El motivo es obligatorio cuando el resultado es Fallido y debe omitirse cuando es Entregado")
    @JsonIgnore
    public boolean isMotivoValido() {
        boolean tieneMotivo = motivo != null && !motivo.isBlank();
        if ("Fallido".equals(resultado)) {
            return tieneMotivo;
        }
        if ("Entregado".equals(resultado)) {
            return !tieneMotivo;
        }
        return true;
    }
}
