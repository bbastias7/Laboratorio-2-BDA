package com.lab2.backend;

import com.lab2.backend.repositories.ReporteRepository;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.webmvc.test.autoconfigure.AutoConfigureMockMvc;
import org.springframework.security.test.context.support.WithMockUser;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import static org.mockito.Mockito.*;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

@SpringBootTest
@AutoConfigureMockMvc
class ReporteControllerTest {
    private static final String URL = "/api/reportes/entregas-fallidas";

    @Autowired
    MockMvc mvc;

    @MockitoBean
    ReporteRepository reportes;

    @Test
    void exigeAutenticacion() throws Exception {
        mvc.perform(get(URL)).andExpect(status().isUnauthorized());
        verifyNoInteractions(reportes);
    }

    @Test
    @WithMockUser(roles = "CLIENTE")
    void rechazaCliente() throws Exception {
        mvc.perform(get(URL)).andExpect(status().isForbidden());
        verifyNoInteractions(reportes);
    }

    @Test
    @WithMockUser(roles = "REPARTIDOR")
    void rechazaRepartidor() throws Exception {
        mvc.perform(get(URL)).andExpect(status().isForbidden());
        verifyNoInteractions(reportes);
    }

    @Test
    @WithMockUser(roles = "DESPACHADOR")
    void devuelveGeoJsonAlDespachador() throws Exception {
        String mapa = """
                {"type":"FeatureCollection","features":[],"sinComuna":2,"actualizadoEn":"2026-12-27T12:00:00Z"}
                """;
        when(reportes.entregasFallidas()).thenReturn(mapa);
        mvc.perform(get(URL).accept("application/geo+json"))
                .andExpect(status().isOk())
                .andExpect(content().contentTypeCompatibleWith("application/geo+json"))
                .andExpect(content().json(mapa));
    }
}
