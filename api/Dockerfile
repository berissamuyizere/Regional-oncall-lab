# Node.js API image for the Regional Health service (C5 hardened).
#
# Two stages so npm never reaches the runtime image: npm bundles its own
# vulnerable deps that we cannot patch, and the app runs `node server.js`.
FROM node:22-bookworm-slim AS build

WORKDIR /usr/src/app
COPY package.json ./
RUN npm install --omit=dev

FROM node:22-bookworm-slim

# apt-get upgrade pulls security-patched OS packages Trivy flags in the base.
# Removing npm/npx drops the last vulnerable node packages from the image.
RUN apt-get update \
    && apt-get upgrade -y \
    && apt-get install -y --no-install-recommends default-mysql-client bash \
    && rm -rf /var/lib/apt/lists/* \
    && rm -rf /usr/local/lib/node_modules/npm /usr/local/bin/npm /usr/local/bin/npx

WORKDIR /usr/src/app

COPY --from=build --chown=node:node /usr/src/app/node_modules ./node_modules
COPY --chown=node:node . .

# DS-0002: drop root for the runtime process.
USER node

EXPOSE 3000

CMD ["node", "server.js"]
