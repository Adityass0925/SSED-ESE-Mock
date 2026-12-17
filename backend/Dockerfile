# TaskFlow backend (Express API) - listens on container port 3000
FROM node:20-alpine

ENV NODE_ENV=production \
    PORT=3000
WORKDIR /app

# Project intentionally has no lockfile -> npm install (not npm ci)
COPY package.json ./
RUN npm install --omit=dev && npm cache clean --force

COPY src ./src

USER node
EXPOSE 3000

HEALTHCHECK --interval=10s --timeout=3s --start-period=20s --retries=5 \
  CMD wget -qO- http://127.0.0.1:3000/health >/dev/null || exit 1

CMD ["node", "src/server.js"]
