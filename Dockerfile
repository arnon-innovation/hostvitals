# The web app for a real server. deploy/compose.yaml starts it, as docs/install-web.md describes.
# The version is the one in .ruby-version.
FROM ruby:4.0.10-slim-trixie AS base
WORKDIR /app
ENV RAILS_ENV=production BUNDLE_DEPLOYMENT=1 BUNDLE_PATH=/usr/local/bundle BUNDLE_WITHOUT=development:test
RUN apt-get update \
 && apt-get install -y --no-install-recommends libpq5 libyaml-0-2 \
 && rm -rf /var/lib/apt/lists/*

FROM base AS build
RUN apt-get update && apt-get install -y --no-install-recommends build-essential libpq-dev libyaml-dev
COPY .ruby-version Gemfile Gemfile.lock ./
RUN bundle install && rm -rf "$BUNDLE_PATH"/ruby/*/cache
COPY . .
# Rails wants the address of a database here, but does not connect to it.
RUN SECRET_KEY_BASE_DUMMY=1 DATABASE_URL=postgres://none bin/rails assets:precompile && rm -rf tmp log

FROM base
COPY --from=build /usr/local/bundle /usr/local/bundle
COPY --from=build /app /app
RUN useradd --uid 1000 app && mkdir tmp log && chown app tmp log
USER app
# Also read the agents from this container, so that one is enough.
ENV READ_IN_PUMA=1
EXPOSE 3000
HEALTHCHECK --interval=30s --timeout=5s --start-period=2m --start-interval=2s \
  CMD ["ruby", "-rnet/http", "-e", "exit Net::HTTP.get_response('127.0.0.1', '/up', 3000).is_a?(Net::HTTPOK)"]
# db:prepare makes the database the first time, and updates it after an update of the app.
CMD ["sh", "-c", "bin/rails db:prepare && exec bundle exec puma"]
