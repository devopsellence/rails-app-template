# devopsellence Rails app template

Blessed Rails baseline for `devopsellence vibe`.

```sh
rails new my-app \
  -d postgresql \
  -m https://raw.githubusercontent.com/devopsellence/rails-app-template/v0.1.3/template.rb
```

The template creates a Rails 8.1 app with PostgreSQL, Hotwire, Tailwind, Solid
Queue/Cache/Cable, Active Storage, security checks, observability hooks,
Docker, `devopsellence.yml`, `.mise.toml`, and
`.agents/skills/devopsellence-rails-app`.

Run the smoke test:

```sh
ruby test/template_smoke_test.rb
```
