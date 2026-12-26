package com.lab2.backend.controllers;

import com.lab2.backend.model.CentroDistribucion;
import com.lab2.backend.services.CentroDistribucionService;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/centros")
public class CentroDistribucionController {
    private final CentroDistribucionService centros;

    public CentroDistribucionController(CentroDistribucionService centros) {
        this.centros = centros;
    }

    @GetMapping
    public List<CentroDistribucion> listar() {
        return centros.listar();
    }

    @GetMapping(value = "/mapa", produces = "application/geo+json")
    public String mapa() {
        return centros.mapa();
    }
}
