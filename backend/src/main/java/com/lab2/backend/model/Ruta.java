package com.lab2.backend.model;

import java.time.OffsetDateTime;

public record Ruta(long id, long centroId, long repartidorId, long vehiculoId, String estado, OffsetDateTime fecha) { }
