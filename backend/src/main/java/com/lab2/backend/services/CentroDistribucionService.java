package com.lab2.backend.services;

import com.lab2.backend.model.CentroDistribucion;
import com.lab2.backend.repositories.CentroDistribucionRepository;
import org.springframework.stereotype.Service;

import java.util.List;

@Service
public class CentroDistribucionService {
    private final CentroDistribucionRepository centros;

    public CentroDistribucionService(CentroDistribucionRepository centros) {
        this.centros = centros;
    }

    public List<CentroDistribucion> listar() {
        return centros.listar();
    }

    public String mapa() {
        return centros.mapa();
    }
}
