package com.lab2.backend.repositories;

import com.lab2.backend.model.Usuario;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;

import java.util.Optional;

@Repository
public class UsuarioRepository {
    private final JdbcTemplate jdbc;

    public UsuarioRepository(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    public Optional<Usuario> buscarPorKeycloakId(String subject) {
        return jdbc.query("SELECT id, nombre, email, rol FROM usuario WHERE keycloak_id = ?",
                (rs, fila) -> new Usuario(rs.getLong("id"), rs.getString("nombre"),
                        rs.getString("email"), rs.getString("rol")), subject).stream().findFirst();
    }
}
