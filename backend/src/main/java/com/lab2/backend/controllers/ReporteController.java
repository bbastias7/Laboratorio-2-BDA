package com.lab2.backend.controllers;

import com.lab2.backend.services.ReporteService;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

@RestController
@RequestMapping("/api/reportes")
@PreAuthorize("hasRole('DESPACHADOR')")
public class ReporteController {
    private final ReporteService reportes;

    public ReporteController(ReporteService reportes) {
        this.reportes = reportes;
    }

    @PostMapping(value = "/entregas-fallidas/actualizar", produces = "application/geo+json")
    public String actualizarEntregasFallidas() {
        return reportes.actualizarEntregasFallidas();
    }

    @GetMapping(value = "/entregas-fallidas", produces = "application/geo+json")
    public String entregasFallidas() {
        return reportes.entregasFallidas();
    }
}
