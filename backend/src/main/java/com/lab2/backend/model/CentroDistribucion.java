package com.lab2.backend.model;

import com.lab2.backend.dto.PuntoGeoJson;

public record CentroDistribucion(long id, String nombre, String direccion, String ciudad, PuntoGeoJson ubicacion) { }
