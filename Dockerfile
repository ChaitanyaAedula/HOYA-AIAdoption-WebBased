# Build client
FROM node:20-slim AS build
WORKDIR /app
COPY client/package*.json client/
RUN npm --prefix client ci
COPY client client
RUN npm --prefix client run build

# Runtime: Express serves API + built client on one port
FROM node:20-slim
WORKDIR /app
ENV NODE_ENV=production PORT=8080 PROJECTS_ROOT=/data/projects LOCK_CONFIG=true
COPY server/package*.json server/
RUN npm --prefix server ci --include=dev
COPY server server
COPY --from=build /app/client/dist client/dist
EXPOSE 8080
CMD ["npm", "--prefix", "server", "start"]
