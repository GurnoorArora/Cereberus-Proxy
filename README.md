# Nginx Reverse Proxy + Load Balancer in Docker

A production-grade Nginx reverse proxy that load balances traffic across 3 FastAPI replicas — all running in Docker containers connected via a manual bridge network. No Docker Compose. Raw `docker run` only.

---

## What this project does

```
Browser / curl
      │
      ▼ :80
┌─────────────┐
│ nginx-proxy │  ← reverse proxy + load balancer
└─────────────┘
   │    │    │   round-robin
   ▼    ▼    ▼
api-1  api-2  api-3   ← FastAPI replicas (all on proxy-net)
:8000  :8000  :8000
```

The client talks only to Nginx on port 80. Nginx distributes each request across the three FastAPI replicas in round-robin order. The replicas are hidden inside a Docker bridge network and are not directly accessible from outside.

---

## Project structure

```
docker-lb-project/
├── main.py              # FastAPI application
├── requirements.txt     # Python dependencies
├── Dockerfile.api       # Multi-stage build for FastAPI
├── nginx/
│   └── nginx.conf       # Nginx upstream + reverse proxy config
└── Dockerfile.nginx     # Nginx container image
```

---

## Prerequisites

- Linux (Ubuntu 22.04+ recommended)
- Docker installed and running (`docker run hello-world` should succeed)
- Your user added to the `docker` group (no `sudo` needed)

---

## Step-by-step setup

### 1. Build the FastAPI image

```bash
docker build -f Dockerfile.api -t fastapi-app .
```

### 2. Create the bridge network

```bash
docker network create --driver bridge proxy-net
```

This creates a private virtual network. Containers on it find each other by name via Docker's built-in DNS.

### 3. Start the 3 FastAPI replicas

```bash
docker run -d --name api-1 --network proxy-net -e REPLICA_ID=1 fastapi-app
docker run -d --name api-2 --network proxy-net -e REPLICA_ID=2 fastapi-app
docker run -d --name api-3 --network proxy-net -e REPLICA_ID=3 fastapi-app
```

### 4. Build and start Nginx

```bash
docker build -f Dockerfile.nginx -t nginx-proxy .
docker run -d --name nginx-proxy --network proxy-net -p 80:80 nginx-proxy
```

### 5. Test it

```bash
curl localhost     # {"replica": "1", "status": "ok"}
curl localhost     # {"replica": "2", "status": "ok"}
curl localhost     # {"replica": "3", "status": "ok"}
```

Each request rotates to the next replica — that's round-robin load balancing working.

---

## API endpoints

| Method | Route | Description |
|--------|-------|-------------|
| GET | `/` | Returns replica ID and status |
| GET | `/health` | Health check — returns `{"status": "healthy"}` |

---

## Zero-downtime upstream swap

Replace a replica without dropping traffic:

```bash
# Build new version
docker build -f Dockerfile.api -t fastapi-app:v2 .

# Start the replacement container
docker run -d --name api-2-new --network proxy-net -e REPLICA_ID=2-v2 fastapi-app:v2

# Update nginx.conf to point at api-2-new, then hot-reload Nginx
docker exec nginx-proxy nginx -s reload

# Remove the old container
docker stop api-2 && docker rm api-2
```

`nginx -s reload` sends SIGHUP — new workers start with the updated config while existing workers finish serving in-flight requests. No dropped connections.

---

## Useful commands

```bash
# See all running containers
docker ps

# See logs from a container
docker logs api-1
docker logs nginx-proxy

# Get a shell inside a container
docker exec -it nginx-proxy sh

# Verify Docker DNS resolves container names
docker run --rm --network proxy-net busybox nslookup api-1

# Stop and remove everything
docker stop nginx-proxy api-1 api-2 api-3
docker rm nginx-proxy api-1 api-2 api-3
docker network rm proxy-net
```

---

## Hard mode: TLS termination

Generate a self-signed certificate:

```bash
mkdir certs
docker run --rm -v $(pwd)/certs:/certs alpine/openssl req -x509 -nodes \
  -days 365 -newkey rsa:2048 \
  -keyout /certs/nginx.key -out /certs/nginx.crt \
  -subj "/CN=localhost"
```

Add to `nginx.conf`:

```nginx
server {
    listen 443 ssl;
    ssl_certificate     /etc/nginx/certs/nginx.crt;
    ssl_certificate_key /etc/nginx/certs/nginx.key;
    ...
}
```

Run Nginx with the cert volume mounted:

```bash
docker run -d --name nginx-proxy --network proxy-net \
  -p 80:80 -p 443:443 \
  -v $(pwd)/certs:/etc/nginx/certs:ro \
  nginx-proxy
```

Rotate certs without downtime:

```bash
# Generate new cert into the same folder
# Then hot-reload — Nginx picks up the new cert instantly
docker exec nginx-proxy nginx -s reload
```

---

## Key concepts learned

| Concept | What it means |
|--------|---------------|
| Bridge network | A private virtual LAN inside your machine that only your containers can use |
| Docker DNS | Containers on a user-defined network find each other by `--name`, not IP |
| Reverse proxy | Nginx receives all traffic and forwards it to backend servers on your behalf |
| Round-robin | Requests are distributed evenly across replicas in rotation |
| Layer caching | Docker reuses unchanged build steps — copy `requirements.txt` before code to keep pip installs fast |
| `0.0.0.0` vs `127.0.0.1` | Apps inside containers must bind to `0.0.0.0` or other containers can't reach them |
| `nginx -s reload` | Hot-reloads config with zero downtime — no container restart needed |

---

## Common mistakes

**"Connection refused" on curl localhost**
Nginx failed to start. Check: `docker logs nginx-proxy`. Usually the upstream container names in `nginx.conf` don't match the actual `--name` values used in `docker run`.

**Replica always shows "unknown"**
The `-e REPLICA_ID=1` flag was not passed to `docker run`.

**pip install re-runs on every build**
You are copying all files before `requirements.txt`. Put `COPY requirements.txt .` and `RUN pip install` before `COPY . .` to take advantage of Docker layer caching.

**"Name already in use" error**
A container with that name already exists. Run `docker rm <name>` to delete it first.
