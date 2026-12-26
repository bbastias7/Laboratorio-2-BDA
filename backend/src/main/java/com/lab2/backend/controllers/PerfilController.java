package com.lab2.backend.controllers;

import com.lab2.backend.config.AuthUser;
import org.springframework.security.core.annotation.AuthenticationPrincipal;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

@RestController
@RequestMapping("/api")
public class PerfilController {
    @GetMapping("/salud")
    public Map<String, String> salud() {
        return Map.of("estado", "OK");
    }

    @GetMapping("/perfil")
    public AuthUser perfil(@AuthenticationPrincipal Jwt jwt) {
        return AuthUser.from(jwt);
    }
}
