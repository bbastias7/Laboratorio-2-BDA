package com.lab2.backend.model;

import java.time.OffsetDateTime;

public record EventoSeguimiento(long id, long paqueteId, String estado, String descripcion,
                               OffsetDateTime fecha) { }
