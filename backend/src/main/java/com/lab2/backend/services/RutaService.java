package com.lab2.backend.services;

import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.PuntoGeoJson;
import com.lab2.backend.dto.RegistrarIntentoRequest;
import com.lab2.backend.model.IntentoEntrega;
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

    @Transactional
    public IntentoEntrega registrarIntento(long rutaId, long paqueteId, RegistrarIntentoRequest solicitud,
                                           AuthUser actor) {
        Ruta ruta = rutas.buscarParaActualizar(rutaId, actor).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.NOT_FOUND, "Ruta no encontrada"));
        if (!"En reparto".equals(ruta.estado())) {
            throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "La ruta debe estar en reparto para registrar intentos de entrega");
        }
        String resultadoActual = rutas.buscarResultadoAsignacionParaActualizar(rutaId, paqueteId).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.NOT_FOUND, "El paquete no está asignado a esta ruta"));
        if (!"Pendiente".equals(resultadoActual)) {
            throw new ResponseStatusException(HttpStatus.CONFLICT,
                    "El intento de entrega para este paquete en la ruta ya fue cerrado");
        }
        return rutas.registrarIntento(rutaId, paqueteId, solicitud);
    }

    @Transactional
    public String planificar(long centroId) {
        return rutas.planificar(centroId);
    }

    @Transactional
    public Ruta iniciar(long id, AuthUser actor) {
        rutas.buscarParaActualizar(id, actor).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.NOT_FOUND, "Ruta no encontrada"));
        rutas.iniciar(id);
        return rutas.buscarParaActualizar(id, actor).orElseThrow();
    }

    public String seguimiento(long id, AuthUser actor) {
        return rutas.seguimiento(id, actor).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.NOT_FOUND, "Ruta no encontrada"));
    }
}
