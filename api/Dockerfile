# Node.js API image for the Regional Health service (C5 hardened).
FROM node:20-slim

RUN apt-get update \
    && apt-get install -y --no-install-recommends default-mysql-client bash \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --system --gid 10001 app \
    && useradd --system --uid 10001 --gid app --home /usr/src/app --shell /usr/sbin/nologin app

WORKDIR /usr/src/app

COPY package.json ./
RUN npm install --omit=dev \
    && npm cache clean --force

COPY --chown=app:app . .

USER app
EXPOSE 3000

CMD ["node", "server.js"]
