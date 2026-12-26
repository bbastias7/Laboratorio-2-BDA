package com.lab2.backend.model;

import com.lab2.backend.dto.PuntoGeoJson;
import java.time.OffsetDateTime;

public record PosicionVehiculo(long id, long rutaId, PuntoGeoJson posicion, OffsetDateTime registradaEn) { }
