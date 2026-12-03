# Stage 1: Build the React + Vite PWA frontend (always run on native builder arch)
FROM --platform=$BUILDPLATFORM node:26-alpine AS frontend-builder
WORKDIR /build
COPY frontend/package.json frontend/package-lock.json* ./
RUN npm install --no-audit --no-fund
COPY frontend/ ./
RUN npm test && npm run build

# Stage 2: Install Python dependencies and run backend tests
FROM python:3.12-alpine AS backend-builder
WORKDIR /build

COPY backend/requirements.txt ./requirements.txt
RUN python -m venv /opt/test-venv \
    && /opt/test-venv/bin/pip install -r requirements.txt \
    && grep -vE '^(pytest|httpx)([=<>~!]|$)' requirements.txt > requirements-runtime.txt \
    && python -m venv /opt/venv \
    && /opt/venv/bin/pip install -r requirements-runtime.txt \
    && rm -rf /opt/venv/lib/python3.12/site-packages/pip* \
              /opt/venv/lib/python3.12/site-packages/setuptools* \
              /opt/venv/lib/python3.12/site-packages/wheel* \
              /opt/venv/bin/pip*

COPY backend/app ./app
COPY backend/tests ./tests
COPY backend/pytest.ini ./pytest.ini
RUN /opt/test-venv/bin/pytest -q

# Stage 3: Minimal Python FastAPI runtime serving API + built PWA
FROM python:3.12-alpine AS runtime

ENV PYTHONDONTWRITEBYTECODE=1 \
    PYTHONUNBUFFERED=1 \
    PATH="/opt/venv/bin:$PATH" \
    DATA_DIR=/data \
    STATIC_DIR=/app/static \
    FORWARDED_ALLOW_IPS="127.0.0.1,::1"

WORKDIR /app

# Apply Alpine security updates, add tzdata for TZ support, remove base pip/setuptools, and run as non-root user
RUN apk upgrade --no-cache \
    && apk add --no-cache tzdata \
    && rm -rf /usr/local/lib/python3.12/site-packages/pip* \
              /usr/local/lib/python3.12/site-packages/setuptools* \
              /usr/local/lib/python3.12/site-packages/wheel* \
              /usr/local/bin/pip* \
    && addgroup -g 1000 -S kidart \
    && adduser -u 1000 -S -G kidart -h /home/kidart kidart

COPY --from=backend-builder /opt/venv /opt/venv
COPY backend/app ./app
COPY --from=frontend-builder /build/dist ./static

RUN mkdir -p /data && chown -R kidart:kidart /data /app

USER kidart

EXPOSE 8000

CMD ["uvicorn", "app.main:app", "--host", "0.0.0.0", "--port", "8000", "--proxy-headers"]
