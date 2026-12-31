FROM node:22-alpine

WORKDIR /app
ENV NODE_ENV=production

COPY server-app/package.json server-app/package-lock.json ./
RUN npm ci --omit=dev

COPY server-app/src ./src
COPY server-app/certs ./certs
COPY server-app/scripts ./scripts
COPY assets/calendar ./assets/calendar

EXPOSE 8080
CMD ["npm", "start"]
