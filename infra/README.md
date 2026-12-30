# Infrastructure

## Staging

| Item | Value |
|---|---|
| Platform | Fly.io |
| App | `gripquest-api-staging` |
| Region | `fra` |
| Config | `infra/fly/staging.toml` |
| Machine | `shared-cpu-1x`, 512 MB, one machine |
| Container port | 8000 |
| Health check | `GET /health` |
| URL | https://gripquest-api-staging.fly.dev |

The image is built from `backend/Dockerfile` with the repository root as the Docker build context; `.dockerignore` limits the context to the backend. No local Docker daemon is needed: both CI and the manual command below use the Fly remote builder.

Stage 0 has no database, Redis, R2, Sentry, or runtime secrets. Only the health endpoint is exposed.

## Deploy

The Fly app must already exist in the `personal` organization. First-time setup:

```bash
flyctl auth login
flyctl apps create gripquest-api-staging --org personal
```

CI deploys on every push to `main` after backend checks pass. The deploy job runs from the repository root:

```bash
flyctl deploy . --remote-only --ha=false --config infra/fly/staging.toml
```

`--ha=false` keeps staging at one machine. The same command can be run manually by a logged-in operator with the same result.

The GitHub Actions job uses the environment named `staging` and the environment secret `FLY_API_TOKEN`. Create an app-scoped deploy token and store its complete value, including the `FlyV1 ` prefix, in that environment secret:

```bash
flyctl tokens create deploy -a gripquest-api-staging --name github-actions-staging --expiry 8760h
```

Do not put the token in a file, in the repository, or in a workflow. Rotate it before it expires and update the environment secret.

## Secrets

- `FLY_API_TOKEN` — GitHub Environment `staging` secret, used only by the deploy job.
- Stage 0 has no application runtime secrets.

Runtime secrets for later stages (database, Redis, R2, Sentry) belong in Fly, not in GitHub Actions or the repository:

```bash
flyctl secrets set NAME=value -a gripquest-api-staging
```

Do not create or add those secrets until the corresponding stage is implemented.

## Verification

```bash
curl -fsS https://gripquest-api-staging.fly.dev/health
# {"status":"ok"}

flyctl status -a gripquest-api-staging
flyctl logs -a gripquest-api-staging
```
