# =============================================================
# STAGE 1 — builder
# =============================================================
# This stage exists ONLY to install Python packages.
# It never runs your app. It gets completely thrown away
# after the build — none of these layers ship in your image.
# =============================================================

# AS builder gives this stage a name so we can reference
# it later with COPY --from=builder
FROM python:3.12-slim AS builder

# Set the working directory inside the builder container.
# Every command after this runs from /app.
WORKDIR /app

# Copy requirements.txt FIRST — before any app code.
# Why? Docker caches each layer. If requirements.txt hasn't
# changed, Docker reuses the cached pip install layer and
# skips re-downloading packages entirely. Huge time saver.
COPY requirements.txt .

# Install all packages into /install instead of the default
# Python path. This isolates JUST the packages into one clean
# folder so we can copy them precisely into stage 2.
#
# --no-cache-dir  → don't store pip's download cache (keeps
#                   the layer smaller)
# --prefix=/install → install into /install not /usr/local
RUN pip install --no-cache-dir --prefix=/install -r requirements.txt


# =============================================================
# STAGE 2 — runtime
# =============================================================
# This is the ONLY stage that ends up in your final image.
# It starts completely fresh from a clean python:3.12-slim.
# No build tools, no pip cache, no leftovers from stage 1 —
# only what we explicitly copy in.
# =============================================================

FROM python:3.12-slim AS runtime

# Create a non-root user called appuser.
# Containers run as root by default which is a security risk —
# if someone exploits your app they'd have root inside the
# container. Running as a normal user limits the blast radius.
RUN useradd -m appuser

# Same working directory as stage 1 — keeps paths consistent.
WORKDIR /app

# This is the key multi-stage instruction.
# --from=builder  → reach back into the builder stage
# /install        → grab everything installed there
# /usr/local      → merge it into the runtime Python path
#
# Result: your packages are available in the runtime image
# but none of the builder tooling came along for the ride.
COPY --from=builder /install /usr/local

# Copy your app code into the runtime image.
# --chown=appuser:appuser makes appuser the owner of these
# files. If we skipped this, the files would be owned by
# root and appuser might not be able to read them.
COPY --chown=appuser:appuser main.py .

# Switch from root to appuser for everything that follows,
# including the CMD. The container process now runs as a
# normal unprivileged user.
USER appuser

# The command Docker runs when the container starts.
# Written as a JSON array — each word is a separate element.
# Do NOT use --reload here (that's for local dev only).
#
# --host 0.0.0.0 is CRITICAL.
# Without it, uvicorn binds to 127.0.0.1 (loopback only).
# Inside Docker, 127.0.0.1 means "this container only" —
# Nginx running in another container cannot reach it.
# 0.0.0.0 means "accept connections from anywhere on the
# network" which is what lets Nginx talk to this container.
CMD ["uvicorn", "main:app", "--host", "0.0.0.0", "--port", "8000"]