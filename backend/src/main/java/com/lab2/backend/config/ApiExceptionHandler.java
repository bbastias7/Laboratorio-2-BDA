package com.lab2.backend.config;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.dao.DataAccessException;
import org.springframework.http.HttpStatus;
import org.springframework.http.ProblemDetail;
import org.springframework.web.bind.MethodArgumentNotValidException;
import org.springframework.web.bind.annotation.ExceptionHandler;
import org.springframework.web.bind.annotation.RestControllerAdvice;

import java.sql.SQLException;
import java.util.LinkedHashMap;
import java.util.Map;

@RestControllerAdvice
public class ApiExceptionHandler {
    private static final Logger log = LoggerFactory.getLogger(ApiExceptionHandler.class);

    @ExceptionHandler(MethodArgumentNotValidException.class)
    ProblemDetail datosInvalidos(MethodArgumentNotValidException ex) {
        Map<String, String> campos = new LinkedHashMap<>();
        ex.getBindingResult().getFieldErrors().forEach(error ->
                campos.putIfAbsent(error.getField(), error.getDefaultMessage()));
        ProblemDetail problema = ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Datos de entrada inválidos");
        problema.setProperty("campos", campos);
        return problema;
    }

    @ExceptionHandler(DataAccessException.class)
    ProblemDetail errorBaseDatos(DataAccessException ex) {
        Throwable causa = ex.getMostSpecificCause();
        if (causa instanceof SQLException sql && sql.getSQLState() != null) {
            return switch (sql.getSQLState()) {
                case "P2001" -> ProblemDetail.forStatusAndDetail(HttpStatus.UNPROCESSABLE_CONTENT,
                        "La dirección está fuera de las zonas de cobertura");
                case "P2002" -> ProblemDetail.forStatusAndDetail(HttpStatus.UNPROCESSABLE_CONTENT,
                        "El cliente del envío debe ser un cliente registrado");
                case "P2003" -> ProblemDetail.forStatusAndDetail(HttpStatus.UNPROCESSABLE_CONTENT,
                        "Se requiere ubicación GPS para confirmar la entrega");
                case "P2004" -> ProblemDetail.forStatusAndDetail(HttpStatus.UNPROCESSABLE_CONTENT,
                        "La ubicación GPS supera los 100 metros permitidos respecto al destino");
                case "P2005" -> ProblemDetail.forStatusAndDetail(HttpStatus.NOT_FOUND,
                        "Centro de distribución no encontrado");
                case "P2006" -> ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT,
                        "No hay vehículos o repartidores disponibles en el centro");
                case "P2007" -> ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT,
                        "El centro no tiene paquetes pendientes por planificar");
                case "P2008" -> ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT,
                        "Solo se puede iniciar una ruta planificada");
                case "22023" -> ProblemDetail.forStatusAndDetail(HttpStatus.BAD_REQUEST, "Coordenadas inválidas");
                case "23503", "23505", "23514" -> ProblemDetail.forStatusAndDetail(HttpStatus.CONFLICT,
                        "La operación viola una restricción de integridad");
                default -> errorInterno(ex);
            };
        }
        return errorInterno(ex);
    }

    private ProblemDetail errorInterno(DataAccessException ex) {
        log.error("Error de persistencia", ex);
        return ProblemDetail.forStatusAndDetail(HttpStatus.INTERNAL_SERVER_ERROR, "No se pudo completar la operación");
    }
}
