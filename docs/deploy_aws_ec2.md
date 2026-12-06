# Despliegue del Servidor en AWS EC2 (Capa Gratuita / Free Tier)

Esta guía sube **Play Sector X** (`rust_master` + `godot --headless --server` + `librust_core.so`) a una instancia **AWS EC2 Linux** (`t2.micro`, `t3.micro` o `t4g.micro` Graviton).

> **Nota sobre ECS vs EC2:** En AWS Free Tier la máquina virtual Linux gratis es **EC2**. El tráfico de juego usa **ENet sobre UDP** (`8910`), así que **no** lo pongas detrás de un *Application Load Balancer* (ALB): conéctate directo a la IP pública de la EC2.

---

## 1. Abrir puertos en el Security Group de AWS EC2

En la consola de AWS → **EC2** → tu instancia → pestaña **Security** → clic en tu **Security Group** → **Edit inbound rules**:

| Tipo | Protocolo | Puerto | Origen | Uso |
| :--- | :--- | :--- | :--- | :--- |
| SSH | TCP | `22` | **My IP** | Administración SSH |
| Custom TCP | TCP | `8787` | `0.0.0.0/0` | Master Server (`GET /api/servers` público; `/heartbeat` y `/launch` protegidos con `PLAY_SECTOR_X_MASTER_SECRET`) |
| Custom UDP | UDP | `8788` | `0.0.0.0/0` | Ping del navegador de servidores (solo responde prefijo `PING:`) |
| Custom UDP | UDP | `8910` | `0.0.0.0/0` | Tráfico del juego (**ENet UDP**, ¡no TCP!). Si luego abres varias salas, usa `8910-8915`. |

> Opcional: si reinicias mucho la instancia, asigna una **Elastic IP** (es gratis mientras esté asociada a una instancia EC2 encendida en la cuenta aplicable; revisa tu plan de AWS). Si no usas Elastic IP, deja `PUBLIC_IP=` vacío en `/etc/play-sector-x/server.env` para que `run_server.sh` detecte la IP nueva automáticamente en cada arranque.

---

## 2. Instalar y arrancar en 3 comandos (dentro de la EC2 por SSH)

Conéctate a tu instancia (Ubuntu 24.04 o Amazon Linux 2023, `x86_64` o `arm64`):

```bash
git clone https://github.com/pirataProJaker/kgada.git play-sector-x
cd play-sector-x
chmod +x deploy/aws/setup_aws.sh
./deploy/aws/setup_aws.sh
```

¿Qué hace `setup_aws.sh` automáticamente?
1. Detecta si tu EC2 es **`x86_64`** (`t2`/`t3`) o **`arm64`** (`t4g` Graviton).
2. Si tienes menos de 2.5 GB de RAM (ej. `1 GB` en Free Tier), crea **2 GB de swap** (`/swapfile`) para que `cargo build --release` no se quede sin memoria.
3. Instala `gcc`, `rustup`/Cargo y descarga **Godot 4.7.2 Linux** en `/opt/godot/godot`.
4. Compila `rust_core/target/release/librust_core.so` y `rust_master/target/release/play_sector_x_master` (con `-j 1` en instancias de 1 GB RAM).
5. Refresca la caché GDScript (`--import --quit`).
6. Genera `/etc/play-sector-x/server.env` (`chmod 600`) con un `PLAY_SECTOR_X_MASTER_SECRET` aleatorio de 256 bits y tu `PUBLIC_IP` (vía IMDSv2).
7. Instala y enciende el servicio **`play-sector-x.service`** en `systemd` (con `KillMode=control-group` para no dejar procesos Godot huérfanos al reiniciar).

---

## 3. Verificar que está vivo

Espera ~10 segundos a que Godot cargue `caspian_frontier_1km` (en modo `--headless` ahora omite las 200+ texturas del atlas para ahorrar ~300 MB de RAM):

```bash
sudo systemctl status play-sector-x --no-pager
curl -s http://127.0.0.1:8787/health
curl -s http://127.0.0.1:8787/api/servers
```

Desde tu PC con Windows (PowerShell), reemplaza `TU_IP_AWS` y prueba:

```powershell
Invoke-RestMethod http://TU_IP_AWS:8787/api/servers
```

Debe aparecer tu sala `"Play Sector X AWS #1"` con `"address": "TU_IP_AWS"` y `"port": 8910`.

---

## 4. Conectarte desde el juego (Windows)

1. Abre **Play Sector X** → **Multijugador**.
2. Abajo a la derecha, en **Master (AWS/LAN)**, pega `TU_IP_AWS` (o `http://TU_IP_AWS:8787`) y pulsa **Aplicar**.
   - Se guarda automáticamente en `user://network.cfg` para no volver a escribirla.
3. Doble clic en **Play Sector X AWS #1** → elige apodo y equipo **Alfa** o **Bravo** → **DESPLEGAR**.
   - También puedes pasar `-- --master-url=http://TU_IP_AWS:8787` al lanzar el juego.

---

## 5. Comandos útiles de mantenimiento

```bash
# Ver logs en vivo
journalctl -u play-sector-x -f

# Reiniciar servidor
sudo systemctl restart play-sector-x

# Actualizar desde GitHub y recompilar
cd ~/play-sector-x
git pull
cd rust_core && cargo build --release -j 1
cd ../rust_master && cargo build --release -j 1
sudo systemctl restart play-sector-x

# Ver consumo de RAM en la EC2
free -h
```

### Lanzar una segunda sala (solo con tu secreto)
> Recomendado solo si tu EC2 tiene `>= 2 GB` de RAM (`MAX_ROOMS=2` en `/etc/play-sector-x/server.env` y abre UDP `8911`).

```bash
source /etc/play-sector-x/server.env
curl -X POST http://127.0.0.1:8787/api/servers/launch \
  -H "Content-Type: application/json" \
  -H "X-Master-Secret: $PLAY_SECTOR_X_MASTER_SECRET" \
  -d '{"name":"Sala #2","map_id":"caspian_frontier_1km"}'
```
