#!/usr/bin/env python3
"""HTTP checks for the five Lab 2 features. Run against a freshly installed database."""
import json
import os
import urllib.error
import urllib.parse
import urllib.request

API = os.getenv("API_URL", "http://localhost:8080")
KC = os.getenv("KEYCLOAK_URL", "http://localhost:8081")
PASSWORD = os.getenv("DEMO_PASSWORD", "Grupo5Demo!")


def token(email):
    data = urllib.parse.urlencode({"grant_type": "password", "client_id": "logistica-cli",
                                   "username": email, "password": PASSWORD}).encode()
    url = f"{KC}/realms/logistica-g5/protocol/openid-connect/token"
    with urllib.request.urlopen(url, data) as r:
        return json.load(r)["access_token"]


def call(method, path, bearer, body=None, status=200):
    req = urllib.request.Request(API + path, method=method,
                                 data=None if body is None else json.dumps(body).encode(),
                                 headers={"Authorization": f"Bearer {bearer}", "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(req) as r:
            code, raw = r.status, r.read()
    except urllib.error.HTTPError as e:
        code, raw = e.code, e.read()
    assert code == status, f"{method} {path}: {code} != {status}: {raw[:300]}"
    return json.loads(raw) if raw else None


def point(lng, lat):
    return {"type": "Point", "coordinates": [lng, lat]}


admin, client = token("despachador@grupo5.cl"), token("cliente1@grupo5.cl")
drivers = {n: token(f"repartidor{n}@grupo5.cl") for n in (1, 2, 3, 4)}
shipment = {"peso": 1, "volumen": 0.1, "direccionDestino": "Prueba Lab 2", "fechaCompromiso": "2027-03-01T12:00:00"}

# F1: the center comes from the coverage polygon.
created = call("POST", "/api/paquete", client, dict(shipment, ubicacionDestino=point(-70.65, -33.45)), 201)
assert created["centroDistId"] == 1, created
call("POST", "/api/paquete", client, dict(shipment, ubicacionDestino=point(-70.0, -33.0)), 422)

# F3: balanced routes, one per free vehicle and driver.
call("POST", "/api/ruta/optimizar", client, {"centroDistId": 1}, 403)
plan = call("POST", "/api/ruta/optimizar", admin, {"centroDistId": 1}, 201)
routes = [f for f in plan["features"] if f["properties"]["tipo"] == "ruta"]
assert len(routes) >= 2 and plan["sinAsignar"] == 0, plan
call("POST", "/api/ruta/optimizar", admin, {"centroDistId": 1}, 409)

stop = next(f for f in plan["features"] if f["properties"].get("codigo") == created["codigo"])
route_id = stop["properties"]["rutaId"]
owner = next(t for t in drivers.values() if route_id in [r["rutaId"] for r in call("GET", "/api/ruta", t)])
outsider = next(t for t in drivers.values() if route_id not in [r["rutaId"] for r in call("GET", "/api/ruta", t)])
vehicle = call("GET", f"/api/ruta/{route_id}", owner)["vehiculoId"]

# F4: GPS report, remaining route and remaining distance.
before = call("GET", f"/api/ruta/{route_id}/seguimiento", owner)
assert before["distanciaRestanteMetros"] > 0, before
call("POST", f"/api/vehiculos/{vehicle}/posicion", owner, {"ubicacion": point(-70.65, -33.4501)}, 201)
call("POST", f"/api/vehiculos/{vehicle}/posicion", outsider, {"ubicacion": point(-70.65, -33.45)}, 403)
after = call("GET", f"/api/ruta/{route_id}/seguimiento", admin)
vehicle_point = next(f for f in after["features"] if f["properties"]["tipo"] == "vehiculo")
assert vehicle_point["geometry"]["coordinates"] == [-70.65, -33.4501], vehicle_point
assert any(f["geometry"]["type"] == "LineString" for f in after["features"])
call("GET", f"/api/ruta/{route_id}/seguimiento", outsider, status=403)
call("GET", f"/api/ruta/{route_id}/seguimiento", client, status=403)

# F2: delivery only within 100 m.
path = f"/api/paquete/{created['paqueteId']}/entregado"
call("PATCH", path, owner, {"rutaId": route_id}, 422)
call("PATCH", path, owner, {"rutaId": route_id, "ubicacion": point(-70.65, -33.4487)}, 422)
done = call("PATCH", path, owner, {"rutaId": route_id, "ubicacion": point(-70.65, -33.4496)})
assert done["estado"] == "Entregado", done

# F5: GeoJSON from the materialized view, refreshed on demand.
call("POST", "/api/reportes/refrescar", admin, {})
report = call("GET", "/api/reportes/entregas-fallidas", admin)
assert len(report["features"]) >= 30 and sum(f["properties"]["fallidas"] for f in report["features"]) > 0
call("GET", "/api/reportes/entregas-fallidas", client, status=403)
print("Pruebas HTTP del Lab 2 aprobadas")
