package com.lab2.backend.model;

import com.lab2.backend.dto.PuntoGeoJson;

import java.time.OffsetDateTime;

public record IntentoEntrega(
        long rutaId,
        long paqueteId,
        String resultado,
        String estadoPaquete,
        PuntoGeoJson posicion,
        Double distanciaMetros,
        String motivo,
        OffsetDateTime fechaResultado) { }
