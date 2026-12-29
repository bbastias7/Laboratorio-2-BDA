"""Pruebas de integración contra la base y el realm de demostración del Lab 2."""
import json
import os
from datetime import datetime, timedelta, timezone
from urllib.error import HTTPError
from urllib.parse import urlencode
from urllib.request import Request, urlopen


API = os.getenv("API_URL", "http://localhost:8080")
ISSUER = os.getenv("KEYCLOAK_ISSUER", "http://localhost:8081/realms/logistica-lab2")


def token(usuario):
    datos = urlencode({"client_id": "logistica-cli", "grant_type": "password",
                       "username": usuario + "@lab2.test", "password": "Lab2Demo2026!"}).encode()
    peticion = Request(ISSUER + "/protocol/openid-connect/token", data=datos, method="POST")
    with urlopen(peticion, timeout=15) as respuesta:
        return json.load(respuesta)["access_token"]


def api(metodo, ruta, esperado, jwt=None, objeto=None, tipo="application/json"):
    headers = {"Accept": "application/json, application/geo+json, application/problem+json"}
    if jwt:
        headers["Authorization"] = "Bearer " + jwt
    datos = None
    if objeto is not None:
        datos = json.dumps(objeto).encode()
        headers["Content-Type"] = tipo
    peticion = Request(API + ruta, data=datos, headers=headers, method=metodo)
    try:
        respuesta = urlopen(peticion, timeout=15)
    except HTTPError as error:
        respuesta = error
    with respuesta:
        cuerpo = respuesta.read()
        if respuesta.code != esperado:
            raise AssertionError(f"{metodo} {ruta}: esperado {esperado}, obtenido {respuesta.code}: {cuerpo!r}")
        if esperado < 400 and ruta.endswith(("/mapa", "/seguimiento", "/entregas-fallidas", "/actualizar", "/1/rutas")):
            assert respuesta.headers.get_content_type() == "application/geo+json"
        print(f"OK {metodo:4} {ruta:45} {respuesta.code}")
        return json.loads(cuerpo) if cuerpo and "json" in respuesta.headers.get("Content-Type", "") else None


def punto(longitud, latitud):
    return {"type": "Point", "coordinates": [longitud, latitud]}


def main():
    assert api("GET", "/api/salud", 200)["estado"] == "OK"
    api("GET", "/api/perfil", 401)
    api("GET", "/api/perfil", 401, "token-invalido")
    cliente = token("cliente1")
    cliente2 = token("cliente2")
    chofer = token("repartidor1")
    chofer2 = token("repartidor2")
    dispatcher = token("despachador")
    assert api("GET", "/api/perfil", 200, cliente)["rol"] == "cliente"
    assert api("GET", "/api/perfil", 200, dispatcher)["rol"] == "despachador"

    centros = api("GET", "/api/centros", 200, cliente)
    assert len(centros) == 2 and centros[0]["ubicacion"]["type"] == "Point"
    mapa = api("GET", "/api/centros/mapa", 200, cliente)
    assert mapa["type"] == "FeatureCollection"
    assert sorted(m["geometry"]["type"] for m in mapa["features"]) == ["Point", "Point", "Polygon", "Polygon"]

    ruta_reporte = "/api/reportes/entregas-fallidas"
    api("GET", ruta_reporte, 401)
    api("GET", ruta_reporte, 403, cliente)
    api("GET", ruta_reporte, 403, chofer)
    reporte = api("GET", ruta_reporte, 200, dispatcher)
    assert reporte["type"] == "FeatureCollection" and reporte["sinComuna"] >= 0
    assert datetime.fromisoformat(reporte["actualizadoEn"]).tzinfo is not None
    assert len(reporte["features"]) == 32
    fallos = {f["properties"]["nombre"]: f["properties"]["intentosFallidos"] for f in reporte["features"]}
    assert fallos["Estación Central"] > fallos["Santiago"] > fallos["Recoleta"] > 0
    for comuna in reporte["features"]:
        assert comuna["geometry"]["type"] == "MultiPolygon"
        assert comuna["properties"]["intentosFallidos"] >= 0

    listado = api("GET", "/api/paquetes", 200, cliente)
    assert listado and all(p["clienteId"] == 4 for p in listado)
    api("GET", "/api/paquetes/3", 404, cliente)
    api("GET", "/api/paquetes/3/eventos", 404, cliente)
    api("GET", "/api/paquetes/3", 200, cliente2)
    api("GET", "/api/paquetes/1", 200, chofer)
    api("GET", "/api/paquetes/1", 404, chofer2)
    api("GET", "/api/paquetes/1", 200, dispatcher)
    api("GET", "/api/paquetes?tamano=101", 400, dispatcher)
    assert len(api("GET", "/api/paquetes?pagina=0&tamano=1", 200, dispatcher)) == 1

    solicitud = {"direccionDestino": "Envío de verificación", "destino": punto(-70.66, -33.45),
                 "peso": 1.25, "volumen": 0.2,
                 "fechaCompromiso": (datetime.now(timezone.utc) + timedelta(days=2)).isoformat()}
    ultimo_id_antes = api("GET", "/api/paquetes?tamano=1", 200, dispatcher)[0]["id"]
    api("POST", "/api/paquetes", 403, chofer, solicitud)
    api("POST", "/api/paquetes", 403, cliente, {**solicitud, "clienteId": 5})
    api("POST", "/api/paquetes", 400, dispatcher, solicitud)
    api("POST", "/api/paquetes", 400, dispatcher, {**solicitud, "clienteId": 4.9})
    api("POST", "/api/paquetes", 400, cliente, {**solicitud, "direccionDestino": "Calle\x00A"})
    api("POST", "/api/paquetes", 400, cliente, {**solicitud, "fechaCompromiso": "2020-01-01T00:00:00Z"})
    api("POST", "/api/paquetes", 422, dispatcher, {**solicitud, "clienteId": 2})
    api("POST", "/api/paquetes", 400, cliente, {**solicitud, "peso": 0})
    api("POST", "/api/paquetes", 400, cliente, {**solicitud, "destino": punto(-70.66, 91)})
    api("POST", "/api/paquetes", 400, cliente, {**solicitud, "destino": punto(None, -33.45)})
    api("POST", "/api/paquetes", 422, cliente, {**solicitud, "destino": punto(0, 0)})
    # La frontera del polígono se excluye, como especifica ST_Contains.
    api("POST", "/api/paquetes", 422, cliente, {**solicitud, "destino": punto(-70.73, -33.45)})
    assert api("GET", "/api/paquetes?tamano=1", 200, dispatcher)[0]["id"] == ultimo_id_antes
    nuevo = api("POST", "/api/paquetes", 201, cliente, solicitud)
    assert nuevo["centroId"] == 1 and nuevo["clienteId"] == 4 and nuevo["estado"] == "Registrado"
    assert nuevo["destino"] == solicitud["destino"]
    eventos = api("GET", f"/api/paquetes/{nuevo['id']}/eventos", 200, cliente)
    assert len(eventos) == 1 and eventos[0]["estado"] == "Registrado"
    api("GET", f"/api/paquetes/{nuevo['id']}", 404, cliente2)
    oriente = api("POST", "/api/paquetes", 201, dispatcher,
                  {**solicitud, "clienteId": 5, "destino": punto(-70.605, -33.43)})
    assert oriente["centroId"] == 2  # Superposición: gana el centro más próximo.

    api("GET", "/api/rutas", 403, cliente)
    assert [r["id"] for r in api("GET", "/api/rutas", 200, chofer)] == [1]
    api("GET", "/api/rutas/1/seguimiento", 404, chofer2)
    api("GET", "/api/rutas/1/seguimiento", 403, cliente)
    sin_gps = api("GET", "/api/rutas/2/seguimiento", 200, dispatcher)
    assert sin_gps["ultimaPosicionEn"] is None
    destinos = [f["properties"] for f in sin_gps["features"] if f["properties"]["tipo"] == "entrega"]
    assert len(destinos) == 1 and destinos[0]["paqueteId"] == 3 and destinos[0]["distanciaMetros"] is None
    gps = punto(-70.66, -33.451)
    api("POST", "/api/rutas/1/posiciones", 403, dispatcher, gps)
    api("POST", "/api/rutas/1/posiciones", 404, chofer2, gps)
    api("POST", "/api/rutas/2/posiciones", 409, chofer2, gps)
    api("POST", "/api/rutas/1/posiciones", 400, chofer, punto(0, -91))
    api("POST", "/api/rutas/1/posiciones", 400, chofer, punto("-70.66", "-33.451"))
    api("POST", "/api/rutas/1/posiciones", 400, chofer, {"type": "Point", "coordinates": [1]})
    api("POST", "/api/rutas/1/posiciones", 400, chofer, {"type": "LineString", "coordinates": [1, 2]})
    api("POST", "/api/rutas/1/posiciones", 201, chofer, punto(-70.664, -33.447))
    posicion = api("POST", "/api/rutas/1/posiciones", 201, chofer, gps, "application/geo+json")
    assert posicion["posicion"] == gps
    seguimiento = api("GET", "/api/rutas/1/seguimiento", 200, dispatcher)
    assert seguimiento["type"] == "FeatureCollection" and seguimiento["rutaId"] == 1
    assert seguimiento["ultimaPosicionEn"] is not None
    assert any(f["geometry"]["type"] == "LineString" for f in seguimiento["features"])
    vehiculo = next(f for f in seguimiento["features"] if f["properties"]["tipo"] == "vehiculo")
    assert vehiculo["geometry"] == gps
    entregas = {f["properties"]["paqueteId"]: f["properties"]["distanciaMetros"]
                for f in seguimiento["features"] if f["properties"]["tipo"] == "entrega"}
    assert set(entregas) == {1, 2} and entregas[1] < 1 and 1900 < entregas[2] < 2000

    # Validaciones de prueba de entrega (sin alterar el estado de los paquetes de prueba)
    intento_lejos = {"resultado": "Entregado", "posicion": punto(-70.664, -33.447)}
    api("POST", "/api/rutas/1/paquetes/1/intentos", 403, dispatcher, intento_lejos)
    api("POST", "/api/rutas/1/paquetes/1/intentos", 404, chofer2, intento_lejos)
    api("POST", "/api/rutas/2/paquetes/3/intentos", 409, chofer2, intento_lejos)
    api("POST", "/api/rutas/1/paquetes/999/intentos", 404, chofer, intento_lejos)
    api("POST", "/api/rutas/1/paquetes/1/intentos", 400, chofer, {"resultado": "Entregado"})
    api("POST", "/api/rutas/1/paquetes/1/intentos", 400, chofer, {"resultado": "Fallido", "posicion": gps})
    api("POST", "/api/rutas/1/paquetes/1/intentos", 400, chofer,
        {"resultado": "Entregado", "posicion": gps, "motivo": "No debe venir motivo"})
    api("POST", "/api/rutas/1/paquetes/1/intentos", 422, chofer, intento_lejos)
    assert api("GET", "/api/paquetes/1", 200, chofer)["estado"] == "En reparto"
    # Route planning, route life cycle and report refresh.
    plan_url = "/api/centros/1/rutas"
    api("POST", plan_url, 403, chofer)
    api("POST", "/api/centros/999/rutas", 404, dispatcher)
    plan = api("POST", plan_url, 201, dispatcher)
    rutas_nuevas = [f["properties"] for f in plan["features"] if f["properties"]["tipo"] == "ruta"]
    paradas = [f["properties"] for f in plan["features"] if f["properties"]["tipo"] == "entrega"]
    assert len(rutas_nuevas) == 2, "repartidor 3 and 4 are the only free drivers"
    assert len({p["paqueteId"] for p in paradas}) == len(paradas) == sum(r["paquetes"] for r in rutas_nuevas)
    assert max(r["paquetes"] for r in rutas_nuevas) - min(r["paquetes"] for r in rutas_nuevas) <= 1
    api("POST", plan_url, 409, dispatcher)

    elegida = rutas_nuevas[0]
    chofer_elegido = token("repartidor3" if elegida["repartidor"] == "Repartidor Tres" else "repartidor4")
    url = f"/api/rutas/{elegida['rutaId']}"
    api("POST", url + "/iniciar", 404, chofer)
    assert api("POST", url + "/iniciar", 200, chofer_elegido)["estado"] == "En reparto"
    api("POST", url + "/iniciar", 409, chofer_elegido)
    mias = sorted((p for p in paradas if p["rutaId"] == elegida["rutaId"]), key=lambda p: p["orden"])
    api("POST", url + "/posiciones", 201, chofer_elegido, punto(-70.665, -33.445))
    seguimiento = api("GET", url + "/seguimiento", 200, chofer_elegido)
    assert any(f["properties"]["tipo"] == "restante" for f in seguimiento["features"])
    recorrido = [f["properties"]["distanciaRecorridoMetros"] for f in seguimiento["features"]
                 if f["properties"]["tipo"] == "entrega"]
    assert recorrido == sorted(recorrido)

    antes = sum(f["properties"]["intentosFallidos"] for f in reporte["features"])
    for indice, parada in enumerate(mias):
        destino = api("GET", f"/api/paquetes/{parada['paqueteId']}", 200, chofer_elegido)["destino"]
        cuerpo = {"resultado": "Entregado", "posicion": destino}
        if indice == 0:
            cuerpo = {"resultado": "Fallido", "posicion": destino, "motivo": "Sin moradores"}
        api("POST", f"{url}/paquetes/{parada['paqueteId']}/intentos", 201, chofer_elegido, cuerpo)
    finalizada = next(r for r in api("GET", "/api/rutas", 200, dispatcher) if r["id"] == elegida["rutaId"])
    assert finalizada["estado"] == "Finalizada"
    api("POST", ruta_reporte + "/actualizar", 403, chofer)
    nuevo_reporte = api("POST", ruta_reporte + "/actualizar", 200, dispatcher)
    despues = sum(f["properties"]["intentosFallidos"] for f in nuevo_reporte["features"])
    assert despues + nuevo_reporte["sinComuna"] == antes + reporte["sinComuna"] + 1
    print("Todas las pruebas de integración pasaron.")


if __name__ == "__main__":
    main()
