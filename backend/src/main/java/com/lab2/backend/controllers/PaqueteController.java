package com.lab2.backend.controllers;

import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.CrearPaqueteRequest;
import com.lab2.backend.model.EventoSeguimiento;
import com.lab2.backend.model.Paquete;
import com.lab2.backend.services.PaqueteService;
import jakarta.validation.Valid;
import jakarta.validation.constraints.Max;
import jakarta.validation.constraints.Min;
import jakarta.validation.constraints.Positive;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.*;

import java.net.URI;
import java.util.List;

@RestController
@RequestMapping("/api/paquetes")
public class PaqueteController {
    private final PaqueteService paquetes;

    public PaqueteController(PaqueteService paquetes) {
        this.paquetes = paquetes;
    }

    @PostMapping
    @PreAuthorize("hasAnyRole('CLIENTE','DESPACHADOR')")
    public ResponseEntity<Paquete> crear(@Valid @RequestBody CrearPaqueteRequest solicitud,
                                        @AuthenticationPrincipal Jwt jwt) {
        Paquete paquete = paquetes.crear(solicitud, AuthUser.from(jwt));
        return ResponseEntity.created(URI.create("/api/paquetes/" + paquete.id())).body(paquete);
    }

    @GetMapping
    public List<Paquete> listar(@RequestParam(defaultValue = "0") @Min(0) int pagina,
                                @RequestParam(defaultValue = "50") @Min(1) @Max(100) int tamano,
                                @AuthenticationPrincipal Jwt jwt) {
        return paquetes.listar(AuthUser.from(jwt), pagina, tamano);
    }

    @GetMapping("/{id}")
    public Paquete buscar(@PathVariable @Positive long id, @AuthenticationPrincipal Jwt jwt) {
        return paquetes.buscar(id, AuthUser.from(jwt));
    }

    @GetMapping("/{id}/eventos")
    public List<EventoSeguimiento> eventos(@PathVariable @Positive long id, @AuthenticationPrincipal Jwt jwt) {
        return paquetes.eventos(id, AuthUser.from(jwt));
    }
}
