# ============================================================================
# MovoX WhatsApp API Gateway
#
# This image wraps the official Evolution API release pinned in ./VERSION.
# It does NOT rebuild upstream from source; it pins an immutable published tag
# and adds a hardened bootstrap entrypoint that:
#   1. binds the app to Render's assigned PORT,
#   2. retries database migrations during cold starts / database scale-to-zero,
#   3. never echoes the database connection string into logs.
#
# Upstream:  https://github.com/evolution-foundation/evolution-api
# Image:     evoapicloud/evolution-api:v2.3.8
# ============================================================================
FROM evoapicloud/evolution-api:v2.3.8

LABEL org.opencontainers.image.title="movox-evolution-api" \
      org.opencontainers.image.description="MovoX WhatsApp API Gateway - Evolution API 2.3.8 on Render" \
      org.opencontainers.image.source="https://github.com/heymovox/movox-evolution-api" \
      org.opencontainers.image.licenses="Apache-2.0"

# Hardened bootstrap (replaces the upstream ENTRYPOINT).
COPY docker/entrypoint.sh /evolution/docker-entrypoint.sh
RUN chmod +x /evolution/docker-entrypoint.sh

# Upstream already sets WORKDIR=/evolution, DOCKER_ENV=true and EXPOSE 8080.
# We keep those settings and override only the entrypoint.

ENTRYPOINT ["/bin/bash", "/evolution/docker-entrypoint.sh"]
