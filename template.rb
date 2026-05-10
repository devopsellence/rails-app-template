# frozen_string_literal: true

APP_NAME = app_name.tr("_", "-")
RUBY_VERSION = "3.4"
NODE_VERSION = "24"
MISE_AVAILABLE = system("mise", "--version", out: File::NULL, err: File::NULL)

def ensure_gem(name, *args, **options)
  return if File.read("Gemfile").match?(/^\s*gem ["']#{Regexp.escape(name)}["']/)

  gem name, *args, **options
end

def run_mise!(*command)
  say_status :run, command.join(" ")
  abort "#{command.join(" ")} failed" unless system(*command)
end

def bundled_with_version
  lines = File.readlines("Gemfile.lock")
  marker_index = lines.index { |line| line.strip == "BUNDLED WITH" }
  return unless marker_index

  lines[marker_index + 1]&.strip
end

def remove_kamal!
  gsub_file "Gemfile", /^# Deploy this application anywhere as a Docker container \[https:\/\/kamal-deploy\.org\]\n/, ""
  gsub_file "Gemfile", /^gem ["']kamal["'], require: false\n/, ""
  gsub_file "Dockerfile", "Use with Kamal or build'n'run by hand", "Use with devopsellence or build'n'run by hand"
  remove_file "config/deploy.yml"
  remove_file "bin/kamal"
  FileUtils.rm_rf ".kamal"
end

ensure_gem "tailwindcss-rails"
ensure_gem "bcrypt"
ensure_gem "pundit"
ensure_gem "view_component"
ensure_gem "pagy"
ensure_gem "lucide-rails"
ensure_gem "aws-sdk-s3", require: false
ensure_gem "sentry-rails"
ensure_gem "opentelemetry-sdk"
ensure_gem "opentelemetry-instrumentation-all"
ensure_gem "opentelemetry-exporter-otlp"

gem_group :development, :test do
  ensure_gem "brakeman", require: false
  ensure_gem "bundler-audit", require: false
  ensure_gem "rubocop-rails-omakase", require: false
end

# Rails ships with Kamal by default, but devopsellence is the blessed deploy
# path for this template. Remove the second deployment system before bundle
# install and again after Rails' own after-bundle hooks have had a chance to
# recreate Kamal config/secrets files.
remove_kamal!

file ".mise.toml", <<~TOML
  [tools]
  ruby = "#{RUBY_VERSION}"
  node = "#{NODE_VERSION}"
TOML
file ".ruby-version", "ruby-#{RUBY_VERSION}\n", force: true

if MISE_AVAILABLE
  say_status :run, "mise trust .mise.toml"
  say_status :warn, "mise trust failed; run `mise trust` after scaffold" unless system("mise", "trust", ".mise.toml")
end

file ".agents/skills/devopsellence-rails-app/SKILL.md", <<~'SKILL'
  ---
  name: devopsellence-rails-app
  description: Use when building, modifying, testing, deploying, or scaling the blessed devopsellence Rails application baseline. Covers Rails 8.1, PostgreSQL, Hotwire, Tailwind, Solid Queue/Cache/Cable, Active Storage, Sentry, OpenTelemetry, security checks, Docker, mise, and devopsellence solo on Linux servers.
  ---

  # devopsellence Rails App

  Use this skill inside apps generated from the devopsellence Rails template.

  ## Defaults

  - Rails 8.1, Ruby 3.4+, PostgreSQL, Puma, Thruster, Hotwire, Turbo, Stimulus, ERB, importmap, Propshaft, and Tailwind.
  - Solid Queue, Solid Cache, and Solid Cable before Redis or Sidekiq.
  - Active Storage with S3-compatible object storage for durable uploads.
  - Built-in Rails authentication with `bcrypt`; use Pundit for authorization.
  - ViewComponent, Pagy, lucide icons, Sentry, OpenTelemetry, Brakeman, bundler-audit, and rubocop-rails-omakase.
  - Minitest, fixtures, Capybara system tests, and focused integration tests.
  - `mise` owns language/tool versions. Do not replace it with ad hoc local setup docs.

  ## Do Not Add By Default

  - Devise, Sidekiq, Redis, React, Next.js, Vite, GraphQL, Elasticsearch, Meilisearch, Kubernetes, or an admin framework.
  - Extra gems before the app has a real product need.
  - A second deployment system. Use devopsellence for deploy, secrets, logs, status, rollback, and node operations.

  ## Build Loop

  1. Inspect the app and the user's request.
  2. Keep changes idiomatic Rails and close to the behavior.
  3. Add or update focused tests.
  4. Run the narrowest useful command first, then broader checks before handoff:
     - `mise install`
     - `mise exec -- bundle install`
     - `bin/rails db:prepare`
     - `bin/rails test`
     - `bin/rails test:system` when UI behavior changed
     - `bin/brakeman`
     - `bundle exec bundler-audit check --update`
  5. Keep production concerns wired while building features: health checks, background jobs, uploads, secrets, logs, and deploy config.

  ## Production Shape

  - Start with one Rails web process, PostgreSQL, Solid tables, object storage, Sentry, OpenTelemetry, JSON logs, and devopsellence deploy.
  - Scale to medium-company shape by adding web nodes, splitting workers, moving PostgreSQL to managed or dedicated infrastructure, and separating Solid Queue/Cache/Cable databases or pools when pressure appears.
  - Keep ordinary-tool escape hatches visible: SSH, Docker, logs, files, SQL, JSON, and cloud CLIs.

  ## devopsellence Loop

  1. Configure `devopsellence.yml` with explicit services, ports, health checks, and worker processes.
  2. Store production secrets with `devopsellence secret set --stdin`; never commit secret values.
  3. Run `devopsellence deploy --dry-run` before production mutations.
  4. After deploy, collect `devopsellence status`, app logs, node logs, and HTTPS evidence when ingress is configured.
SKILL

file "devopsellence.yml", <<~YAML
  schema_version: 1
  organization: solo
  project: #{APP_NAME}
  default_environment: production

  build:
    context: .
    dockerfile: Dockerfile
    platforms:
      - linux/amd64

  services:
    web:
      ports:
        - name: http
          port: 3000
      healthcheck:
        path: /up
        port: 3000
      env:
        RAILS_ENV: production
        SOLID_QUEUE_IN_PUMA: "true"
      secret_refs:
        - name: SECRET_KEY_BASE
          secret: SECRET_KEY_BASE

  tasks:
    release:
      service: web
      command:
        - ./bin/rails
        - db:prepare
YAML

file "bin/jobs", <<~'RUBY'
  #!/usr/bin/env ruby

  require_relative "../config/environment"
  require "solid_queue/cli"

  SolidQueue::Cli.start(ARGV)
RUBY
chmod "bin/jobs", 0o755

initializer "sentry.rb", <<~'RUBY'
  if ENV["SENTRY_DSN"].present?
    Sentry.init do |config|
      config.dsn = ENV["SENTRY_DSN"]
      config.breadcrumbs_logger = [:active_support_logger, :http_logger]
      config.traces_sample_rate = ENV.fetch("SENTRY_TRACES_SAMPLE_RATE", "0.0").to_f
    end
  end
RUBY

initializer "opentelemetry.rb", <<~'RUBY'
  if ENV["OTEL_EXPORTER_OTLP_ENDPOINT"].present?
    require "opentelemetry/sdk"
    require "opentelemetry/exporter/otlp"
    require "opentelemetry/instrumentation/all"

    OpenTelemetry::SDK.configure do |config|
      config.service_name = ENV.fetch("OTEL_SERVICE_NAME", Rails.application.class.module_parent_name.underscore)
      config.use_all
    end
  end
RUBY

environment "config.active_job.queue_adapter = :solid_queue", env: "production"
environment "config.solid_queue.connects_to = { database: { writing: :queue } }", env: "production"

after_bundle do
  unless options[:skip_bundle]
    rails_command "tailwindcss:install"
    rails_command "active_storage:install"
    rails_command "solid_queue:install"
    rails_command "solid_cache:install"
    rails_command "solid_cable:install"
    generate "pundit:install"
    if MISE_AVAILABLE
      run_mise! "mise", "install"
      if (version = bundled_with_version)
        run_mise! "mise", "exec", "--", "gem", "install", "bundler", "-v", version
      end
      run_mise! "mise", "exec", "--", "bundle", "install"
      run_mise! "mise", "exec", "--", "bundle", "check"
    end
    remove_kamal!
  end
end
