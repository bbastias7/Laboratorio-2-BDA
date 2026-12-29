package com.lab2.backend.controllers;

import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.PuntoGeoJson;
import com.lab2.backend.dto.RegistrarIntentoRequest;
import com.lab2.backend.model.IntentoEntrega;
import com.lab2.backend.model.PosicionVehiculo;
import com.lab2.backend.model.Ruta;
import com.lab2.backend.services.RutaService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Positive;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@RequestMapping("/api/rutas")
@PreAuthorize("hasAnyRole('DESPACHADOR','REPARTIDOR')")
public class RutaController {
    private final RutaService rutas;

    public RutaController(RutaService rutas) {
        this.rutas = rutas;
    }

    @GetMapping
    public List<Ruta> listar(@AuthenticationPrincipal Jwt jwt) {
        return rutas.listar(AuthUser.from(jwt));
    }

    @PostMapping("/{id}/iniciar")
    public Ruta iniciar(@PathVariable @Positive long id, @AuthenticationPrincipal Jwt jwt) {
        return rutas.iniciar(id, AuthUser.from(jwt));
    }

    @PostMapping("/{id}/posiciones")
    @PreAuthorize("hasRole('REPARTIDOR')")
    @ResponseStatus(HttpStatus.CREATED)
    public PosicionVehiculo registrarPosicion(@PathVariable @Positive long id,
            @Valid @RequestBody PuntoGeoJson punto, @AuthenticationPrincipal Jwt jwt) {
        return rutas.registrarPosicion(id, punto, AuthUser.from(jwt));
    }

    @PostMapping("/{rutaId}/paquetes/{paqueteId}/intentos")
    @PreAuthorize("hasRole('REPARTIDOR')")
    @ResponseStatus(HttpStatus.CREATED)
    public IntentoEntrega registrarIntento(@PathVariable @Positive long rutaId,
            @PathVariable @Positive long paqueteId,
            @Valid @RequestBody RegistrarIntentoRequest solicitud,
            @AuthenticationPrincipal Jwt jwt) {
        return rutas.registrarIntento(rutaId, paqueteId, solicitud, AuthUser.from(jwt));
    }

    @GetMapping(value = "/{id}/seguimiento", produces = "application/geo+json")
    public String seguimiento(@PathVariable @Positive long id, @AuthenticationPrincipal Jwt jwt) {
        return rutas.seguimiento(id, AuthUser.from(jwt));
    }
}
