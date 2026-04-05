# syntax=docker/dockerfile:1
# check=error=true

# Build and run the collaborative Tiptap + Rails app
# docker build -t test-ydo-tiptap .
# docker run -p 3000:3000 test-ydo-tiptap

ARG RUBY_VERSION=3.4.8
ARG NODE_VERSION=18

# ---- Stage 1: Build Vite frontend assets ----
FROM docker.io/library/node:${NODE_VERSION}-slim AS frontend-build
RUN apt-get update -qq && apt-get install --no-install-recommends -y git ca-certificates && rm -rf /var/lib/apt/lists/*
RUN corepack enable
WORKDIR /app
COPY package.json yarn.lock ./
RUN yarn install --frozen-lockfile
COPY vite.config.ts tsconfig.json ./
COPY app/javascript/ ./app/javascript/
COPY config/vite.json ./config/vite.json
RUN yarn build

# ---- Stage 2: Ruby base ----
FROM docker.io/library/ruby:$RUBY_VERSION-slim AS base
WORKDIR /rails

RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y curl libjemalloc2 sqlite3 && \
    ln -sf /usr/lib/$(uname -m)-linux-gnu/libjemalloc.so.2 /usr/local/lib/libjemalloc.so && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

ENV RAILS_ENV="production" \
    BUNDLE_DEPLOYMENT="1" \
    BUNDLE_PATH="/usr/local/bundle" \
    BUNDLE_WITHOUT="development:test" \
    LD_PRELOAD="/usr/local/lib/libjemalloc.so"

# ---- Stage 3: Build gems ----
FROM base AS build
RUN apt-get update -qq && \
    apt-get install --no-install-recommends -y build-essential git libyaml-dev pkg-config && \
    rm -rf /var/lib/apt/lists /var/cache/apt/archives

COPY Gemfile Gemfile.lock ./
RUN bundle install && \
    rm -rf ~/.bundle/ "${BUNDLE_PATH}"/ruby/*/cache "${BUNDLE_PATH}"/ruby/*/bundler/gems/*/.git

COPY . .

# Copy built Vite assets from frontend stage
COPY --from=frontend-build /app/public/vite /rails/public/vite

# Precompile bootsnap
RUN bundle exec bootsnap precompile app/ lib/

# ---- Stage 4: Final ----
FROM base

COPY --from=build "${BUNDLE_PATH}" "${BUNDLE_PATH}"
COPY --from=build /rails /rails

RUN groupadd --system --gid 1000 rails && \
    useradd rails --uid 1000 --gid 1000 --create-home --shell /bin/bash && \
    chown -R rails:rails db log storage tmp public

# Prepare database (SQLite for dev/demo) as the rails user so it's writable
USER 1000:1000
RUN SECRET_KEY_BASE_DUMMY=1 RAILS_ENV=production bundle exec rails db:prepare

EXPOSE 3000
CMD ["bundle", "exec", "rails", "server", "-b", "0.0.0.0"]
