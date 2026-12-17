# ---------- Stage 1: build the React (Vite) bundle ----------
FROM node:20-alpine AS build
WORKDIR /app
COPY package.json ./
RUN npm install
COPY index.html vite.config.js ./
COPY src ./src
# Version shown in the UI (1.0.0 / 2.0.0 for the Helm upgrade lab)
ARG APP_VERSION=1.0.0
ENV VITE_APP_VERSION=${APP_VERSION}
RUN npm run build

# ---------- Stage 2: serve static files + reverse proxy with Nginx ----------
FROM nginx:1.27-alpine
# nginx.conf is a template: ${BACKEND_HOST}/${BACKEND_PORT} are filled in by the
# official image's envsubst entrypoint at start-up (nginx $variables are untouched).
ENV BACKEND_HOST=backend \
    BACKEND_PORT=3000
COPY nginx.conf /etc/nginx/templates/default.conf.template
COPY --from=build /app/dist /usr/share/nginx/html
EXPOSE 80
HEALTHCHECK --interval=10s --timeout=3s --retries=3 \
  CMD wget -qO- http://127.0.0.1/ >/dev/null || exit 1
