package com.example.demo.controllers;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.test.web.servlet.MockMvc;

import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/** The security filter rejects anonymous callers before any database access. */
@SpringBootTest
@AutoConfigureMockMvc
class MapaControllerSecurityTest {

    @Autowired
    private MockMvc mvc;

    @Test
    void centrosRequiresAuthentication() throws Exception {
        mvc.perform(get("/api/mapa/centros")).andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error").value("No autenticado"));
    }

    @Test
    void comunasRequiresAuthentication() throws Exception {
        mvc.perform(get("/api/mapa/comunas")).andExpect(status().isUnauthorized());
    }
}
