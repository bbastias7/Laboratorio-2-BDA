package com.lab2.backend.dto;

import jakarta.validation.Valid;
import jakarta.validation.constraints.*;
import java.math.BigDecimal;
import java.time.OffsetDateTime;

public record CrearPaqueteRequest(
        @Positive Long clienteId,
        @NotBlank @Size(max = 255) @Pattern(regexp = "[^\\x00]*") String direccionDestino,
        @NotNull @Valid PuntoGeoJson destino,
        @NotNull @DecimalMin("0.01") @Digits(integer = 8, fraction = 2) BigDecimal peso,
        @NotNull @DecimalMin("0.01") @Digits(integer = 8, fraction = 2) BigDecimal volumen,
        @NotNull @FutureOrPresent OffsetDateTime fechaCompromiso) { }
