package com.lab2.backend.services;

import com.lab2.backend.config.AuthUser;
import com.lab2.backend.dto.CrearPaqueteRequest;
import com.lab2.backend.model.EventoSeguimiento;
import com.lab2.backend.model.Paquete;
import com.lab2.backend.repositories.PaqueteRepository;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.AccessDeniedException;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Isolation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.server.ResponseStatusException;

import java.util.List;

@Service
public class PaqueteService {
    private final PaqueteRepository paquetes;

    public PaqueteService(PaqueteRepository paquetes) {
        this.paquetes = paquetes;
    }

    @Transactional
    public Paquete crear(CrearPaqueteRequest solicitud, AuthUser actor) {
        Long clienteId = solicitud.clienteId();
        if (actor.esCliente()) {
            if (clienteId != null && clienteId != actor.id()) {
                throw new AccessDeniedException("No puede crear envíos para otro cliente");
            }
            clienteId = actor.id();
        }
        if (clienteId == null) {
            throw new ResponseStatusException(HttpStatus.BAD_REQUEST, "clienteId es obligatorio para el despachador");
        }
        return buscar(paquetes.crear(clienteId, solicitud), actor);
    }

    public List<Paquete> listar(AuthUser actor, int pagina, int tamano) {
        return paquetes.listar(actor, tamano, (long) pagina * tamano);
    }

    public Paquete buscar(long id, AuthUser actor) {
        return paquetes.buscar(id, actor).orElseThrow(() ->
                new ResponseStatusException(HttpStatus.NOT_FOUND, "Paquete no encontrado"));
    }

    @Transactional(readOnly = true, isolation = Isolation.REPEATABLE_READ)
    public List<EventoSeguimiento> eventos(long id, AuthUser actor) {
        buscar(id, actor);
        return paquetes.eventos(id);
    }
}
