package com.lab2.backend;

import com.lab2.backend.config.ApiExceptionHandler;
import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.PuntoGeoJson;
import com.lab2.backend.dto.RegistrarIntentoRequest;
import com.lab2.backend.model.IntentoEntrega;
import com.lab2.backend.model.Ruta;
import com.lab2.backend.repositories.RutaRepository;
import com.lab2.backend.services.RutaService;
import jakarta.validation.Validation;
import jakarta.validation.Validator;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.dao.DataIntegrityViolationException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.web.server.ResponseStatusException;

import java.lang.reflect.Method;
import java.sql.SQLException;
import java.time.OffsetDateTime;
import java.util.Optional;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.Mockito.*;

class IntentoEntregaTest {

    private Validator validator;
    private RutaRepository rutaRepository;
    private RutaService rutaService;
    private AuthUser repartidor;

    @BeforeEach
    void setUp() {
        validator = Validation.buildDefaultValidatorFactory().getValidator();
        rutaRepository = mock(RutaRepository.class);
        rutaService = new RutaService(rutaRepository);
        repartidor = new AuthUser(2L, "Repartidor Uno", "repartidor1@lab2.test", "repartidor");
    }

    @Test
    void validacionDtoAceptaEntregaSinMotivoYFalloConMotivo() {
        PuntoGeoJson gps = PuntoGeoJson.de(-70.660, -33.451);
        assertThat(validator.validate(new RegistrarIntentoRequest("Entregado", gps, null))).isEmpty();
        assertThat(validator.validate(new RegistrarIntentoRequest("Fallido", gps, "Domicilio cerrado"))).isEmpty();
    }

    @Test
    void validacionDtoRechazaCasosInvalidos() {
        PuntoGeoJson gps = PuntoGeoJson.de(-70.660, -33.451);
        assertThat(validator.validate(new RegistrarIntentoRequest("Entregado", null, null))).isNotEmpty();
        assertThat(validator.validate(new RegistrarIntentoRequest("Fallido", gps, "   "))).isNotEmpty();
        assertThat(validator.validate(new RegistrarIntentoRequest("Entregado", gps, "No corresponde"))).isNotEmpty();
        assertThat(validator.validate(new RegistrarIntentoRequest("Pendiente", gps, null))).isNotEmpty();
        assertThat(validator.validate(new RegistrarIntentoRequest("Entregado", PuntoGeoJson.de(-70.66, 95.0), null)))
                .isNotEmpty();
    }

    @Test
    void servicioRechazaRutaInexistenteONoActiva() {
        RegistrarIntentoRequest req = new RegistrarIntentoRequest("Entregado", PuntoGeoJson.de(-70.66, -33.451), null);
        when(rutaRepository.buscarParaActualizar(99L, repartidor)).thenReturn(Optional.empty());

        assertThatThrownBy(() -> rutaService.registrarIntento(99L, 1L, req, repartidor))
                .isInstanceOf(ResponseStatusException.class)
                .extracting(e -> ((ResponseStatusException) e).getStatusCode())
                .isEqualTo(HttpStatus.NOT_FOUND);

        Ruta planificada = new Ruta(2L, 2L, 2L, 2L, "Planificada", OffsetDateTime.now());
        when(rutaRepository.buscarParaActualizar(2L, repartidor)).thenReturn(Optional.of(planificada));

        assertThatThrownBy(() -> rutaService.registrarIntento(2L, 3L, req, repartidor))
                .isInstanceOf(ResponseStatusException.class)
                .extracting(e -> ((ResponseStatusException) e).getStatusCode())
                .isEqualTo(HttpStatus.CONFLICT);
    }

    @Test
    void servicioRechazaPaqueteNoAsignadoOIntentoYaCerrado() {
        RegistrarIntentoRequest req = new RegistrarIntentoRequest("Entregado", PuntoGeoJson.de(-70.66, -33.451), null);
        Ruta activa = new Ruta(1L, 1L, 1L, 1L, "En reparto", OffsetDateTime.now());
        when(rutaRepository.buscarParaActualizar(1L, repartidor)).thenReturn(Optional.of(activa));
        when(rutaRepository.buscarResultadoAsignacionParaActualizar(1L, 99L)).thenReturn(Optional.empty());

        assertThatThrownBy(() -> rutaService.registrarIntento(1L, 99L, req, repartidor))
                .isInstanceOf(ResponseStatusException.class)
                .extracting(e -> ((ResponseStatusException) e).getStatusCode())
                .isEqualTo(HttpStatus.NOT_FOUND);

        when(rutaRepository.buscarResultadoAsignacionParaActualizar(1L, 1L)).thenReturn(Optional.of("Entregado"));

        assertThatThrownBy(() -> rutaService.registrarIntento(1L, 1L, req, repartidor))
                .isInstanceOf(ResponseStatusException.class)
                .extracting(e -> ((ResponseStatusException) e).getStatusCode())
                .isEqualTo(HttpStatus.CONFLICT);
    }

    @Test
    void servicioRegistraIntentoCuandoRutaYPaqueteEstanActivos() {
        PuntoGeoJson gps = PuntoGeoJson.de(-70.66, -33.451);
        RegistrarIntentoRequest req = new RegistrarIntentoRequest("Entregado", gps, null);
        Ruta activa = new Ruta(1L, 1L, 1L, 1L, "En reparto", OffsetDateTime.now());
        IntentoEntrega esperado = new IntentoEntrega(1L, 1L, "Entregado", "Entregado", gps, 12.5, null,
                OffsetDateTime.now());

        when(rutaRepository.buscarParaActualizar(1L, repartidor)).thenReturn(Optional.of(activa));
        when(rutaRepository.buscarResultadoAsignacionParaActualizar(1L, 1L)).thenReturn(Optional.of("Pendiente"));
        when(rutaRepository.registrarIntento(1L, 1L, req)).thenReturn(esperado);

        IntentoEntrega obtenido = rutaService.registrarIntento(1L, 1L, req, repartidor);
        assertThat(obtenido).isEqualTo(esperado);
        verify(rutaRepository).registrarIntento(1L, 1L, req);
    }

    @Test
    void exceptionHandlerMapeaErroresDePruebaDeEntregaA422() throws Exception {
        ApiExceptionHandler handler = new ApiExceptionHandler();
        Method metodo = ApiExceptionHandler.class.getDeclaredMethod("errorBaseDatos",
                org.springframework.dao.DataAccessException.class);
        metodo.setAccessible(true);

        ProblemDetail sinGps = (ProblemDetail) metodo.invoke(handler,
                new DataIntegrityViolationException("error", new SQLException("sin gps", "P2003")));
        assertThat(sinGps.getStatus()).isEqualTo(HttpStatus.UNPROCESSABLE_CONTENT.value());

        ProblemDetail lejos = (ProblemDetail) metodo.invoke(handler,
                new DataIntegrityViolationException("error", new SQLException("muy lejos", "P2004")));
        assertThat(lejos.getStatus()).isEqualTo(HttpStatus.UNPROCESSABLE_CONTENT.value());
    }
}
