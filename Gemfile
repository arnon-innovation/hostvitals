source "https://rubygems.org"

ruby file: ".ruby-version"

gem "rails", "~> 8.1.4", ">= 8.1.4.1"
gem "propshaft"
gem "pg", "~> 1.1"
gem "puma", ">= 5.0"
gem "importmap-rails"
gem "turbo-rails"

# Reads the agents in the background. It keeps its work in PostgreSQL, so nothing else has to run.
gem "solid_queue", "~> 1.7"

# Accounts and passwords, as in the first version, whose accounts keep working.
gem "devise", "~> 5.0"

group :development, :test do
  gem "debug", require: "debug/prelude"
  gem "bundler-audit", require: false
  gem "brakeman", require: false
  gem "rubocop-rails-omakase", require: false
end
