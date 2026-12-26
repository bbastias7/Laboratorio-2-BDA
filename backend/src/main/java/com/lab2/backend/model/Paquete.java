package com.lab2.backend.model;

import com.lab2.backend.dto.PuntoGeoJson;
import java.math.BigDecimal;
import java.time.OffsetDateTime;

public record Paquete(long id, String codigo, String estado, BigDecimal peso, BigDecimal volumen,
                      String direccionDestino, PuntoGeoJson destino, OffsetDateTime fechaCompromiso,
                      long clienteId, long centroId) { }
