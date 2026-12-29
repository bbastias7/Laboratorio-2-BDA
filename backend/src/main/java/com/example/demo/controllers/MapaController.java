package com.example.demo.controllers;

import com.example.demo.geo.GeoJson;
import com.example.demo.repositories.MapaRepository;
import lombok.RequiredArgsConstructor;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

/** Base-map layers (GeoJSON FeatureCollections). Any authenticated role may read them. */
@RestController
@RequestMapping("/api/mapa")
@RequiredArgsConstructor
public class MapaController {

    private final MapaRepository mapaRepository;

    @GetMapping("/centros")
    public ResponseEntity<String> centros() {
        return geojson(mapaRepository.centros());
    }

    @GetMapping("/comunas")
    public ResponseEntity<String> comunas() {
        return geojson(mapaRepository.comunas());
    }

    private static ResponseEntity<String> geojson(String body) {
        return ResponseEntity.ok().header("Content-Type", GeoJson.MEDIA_TYPE).body(body);
    }
}
