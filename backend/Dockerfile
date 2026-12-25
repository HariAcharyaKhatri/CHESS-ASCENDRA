# Build from repository root: docker build -f backend/Dockerfile -t chess-ascendra-backend .
FROM node:22-alpine AS builder
WORKDIR /app/backend
COPY backend/package*.json ./
RUN npm ci
COPY backend/tsconfig.json ./
COPY backend/src ./src
RUN npm run build

FROM node:22-alpine AS runner
WORKDIR /app/backend
ENV NODE_ENV=production
ENV CONFIG_DIR=/app/config
COPY backend/package*.json ./
RUN npm ci --omit=dev
COPY --from=builder /app/backend/dist ./dist
COPY backend/src/database/migrations ./src/database/migrations
COPY config /app/config
USER node
EXPOSE 3000
CMD ["node", "dist/server.js"]
