package com.lab2.backend.controllers;

import com.lab2.backend.model.CentroDistribucion;
import com.lab2.backend.services.CentroDistribucionService;
import com.lab2.backend.services.RutaService;
import jakarta.validation.constraints.Positive;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/centros")
public class CentroDistribucionController {
    private final CentroDistribucionService centros;

    private final RutaService rutas;

    public CentroDistribucionController(CentroDistribucionService centros, RutaService rutas) {
        this.centros = centros;
        this.rutas = rutas;
    }

    @GetMapping
    public List<CentroDistribucion> listar() {
        return centros.listar();
    }

    @PostMapping(value = "/{id}/rutas", produces = "application/geo+json")
    @PreAuthorize("hasRole('DESPACHADOR')")
    @ResponseStatus(HttpStatus.CREATED)
    public String planificarRutas(@PathVariable @Positive long id) {
        return rutas.planificar(id);
    }

    @GetMapping(value = "/mapa", produces = "application/geo+json")
    public String mapa() {
        return centros.mapa();
    }
}
