package com.example.demo.controllers;

import jakarta.validation.Valid;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import com.example.demo.dto.Dtos.PosicionRequest;
import com.example.demo.config.AuthUser;
import com.example.demo.dto.Pagina;
import com.example.demo.entities.VehiculoEntity;
import com.example.demo.services.VehiculoService;
import lombok.RequiredArgsConstructor;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.web.bind.annotation.*;

import java.util.List;

@RestController
@PreAuthorize("hasRole('DESPACHADOR')")
@RequestMapping("/api/vehiculos")
@RequiredArgsConstructor
public class VehiculoController {
    private final VehiculoService vehiculoService;


    @GetMapping
    public ResponseEntity<List<VehiculoEntity>> findAll(
            @RequestParam(required = false) Integer centroId, @RequestParam(required = false) String q,
            @RequestParam(required = false) Integer page, @RequestParam(required = false) Integer size) {
        return vehiculoService.findPage(centroId, q, page, size).responder();
    }


    @GetMapping("/{id}")
    public ResponseEntity<VehiculoEntity> findById(@PathVariable Integer id) {
        VehiculoEntity vehiculo = vehiculoService.findById(id);
        return ResponseEntity.ok(vehiculo);
    }


    @PostMapping
    public ResponseEntity<VehiculoEntity> saveVehiculo(@jakarta.validation.Valid @RequestBody VehiculoEntity vehiculo) {
        VehiculoEntity nuevoVehiculo = vehiculoService.saveVehiculo(vehiculo);
        return ResponseEntity.status(HttpStatus.CREATED).body(nuevoVehiculo);
    }


    @PutMapping("/{id}")
    public ResponseEntity<VehiculoEntity> updateVehiculo(
            @PathVariable Integer id,
            @jakarta.validation.Valid @RequestBody VehiculoEntity vehiculo) {
        VehiculoEntity vehiculoActualizado = vehiculoService.updateVehiculo(id, vehiculo);
        return ResponseEntity.ok(vehiculoActualizado);
    }


    @DeleteMapping("/{id}")
    public ResponseEntity<Void> deleteVehiculo(@PathVariable Integer id) {
        vehiculoService.deleteVehiculo(id);
        return ResponseEntity.noContent().build();
    }

    /** F4: GPS report of the courier; only for a vehicle with a pending route of his own. */
    @PostMapping("/{id}/posicion")
    @PreAuthorize("hasRole('REPARTIDOR')")
    public ResponseEntity<Void> posicion(@PathVariable Integer id, @Valid @RequestBody PosicionRequest req,
                                         @AuthenticationPrincipal Jwt jwt) {
        vehiculoService.registrarPosicion(id, req.ubicacion(), AuthUser.from(jwt));
        return ResponseEntity.status(HttpStatus.CREATED).build();
    }
}
