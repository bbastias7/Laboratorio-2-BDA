package com.lab2.backend.config;

import org.springframework.security.oauth2.jwt.Jwt;

public record AuthUser(long id, String nombre, String email, String rol) {
    public static AuthUser from(Jwt jwt) {
        Number id = jwt.getClaim("uid");
        return new AuthUser(id.longValue(), jwt.getClaimAsString("nombre_local"),
                jwt.getClaimAsString("email_local"), jwt.getClaimAsString("rol"));
    }

    public boolean esCliente() {
        return "cliente".equals(rol);
    }
}
