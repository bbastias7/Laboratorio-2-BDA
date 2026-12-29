package com.lab2.backend.services;

import com.lab2.backend.repositories.ReporteRepository;
import org.springframework.stereotype.Service;

@Service
public class ReporteService {
    private final ReporteRepository reportes;

    public ReporteService(ReporteRepository reportes) {
        this.reportes = reportes;
    }

    public String actualizarEntregasFallidas() {
        reportes.actualizar();
        return reportes.entregasFallidas();
    }

    public String entregasFallidas() {
        return reportes.entregasFallidas();
    }
}
