package com.lab2.backend.services;

import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.PuntoGeoJson;
import com.lab2.backend.model.PosicionVehiculo;
import com.lab2.backend.model.Ruta;
import com.lab2.backend.repositories.RutaRepository;
import org.springframework.http.HttpStatus;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;

@Service
public class RutaService {
    private final RutaRepository rutas;

    public RutaService(RutaRepository rutas) {
        this.rutas = rutas;
    }

    public List<Ruta> listar(AuthUser actor) {
        return rutas.listar(actor);
    }

    @Transactional
    public PosicionVehiculo registrarPosicion(long id, PuntoGeoJson punto, AuthUser actor) {
        Ruta ruta = rutas.buscarParaActualizar(id, actor).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.NOT_FOUND, "Ruta no encontrada"));
        if (!"En reparto".equals(ruta.estado())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT, "La ruta debe estar en reparto para registrar GPS");
        }
        return rutas.registrarPosicion(id, punto);
    }

    public String seguimiento(long id, AuthUser actor) {
        return rutas.seguimiento(id, actor).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.NOT_FOUND, "Ruta no encontrada"));
    }
}
