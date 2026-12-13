import Testing
@testable import DevBarCore

@Suite("ProcessIconResolver")
struct ProcessIconResolverTests {
    @Test("Resolves runtimes, package managers, and build tools")
    func resolvesRuntimesAndPackageManagers() {
        #expect(ProcessIconResolver.resolve(command: "node server.js") == .node)
        #expect(ProcessIconResolver.resolve(command: "bun run dev") == .bun)
        #expect(ProcessIconResolver.resolve(command: "deno run --allow-net main.ts") == .deno)
        #expect(ProcessIconResolver.resolve(command: "python -m uvicorn main:app") == .python)
        #expect(ProcessIconResolver.resolve(command: "gunicorn app:wsgi") == .python)
        #expect(ProcessIconResolver.resolve(command: "go run ./cmd/api") == .go)
        #expect(ProcessIconResolver.resolve(command: "java -jar target/app.jar") == .java)
        #expect(ProcessIconResolver.resolve(command: "./gradlew bootRun") == .java)
        #expect(ProcessIconResolver.resolve(command: "cargo run --release") == .rust)
        #expect(ProcessIconResolver.resolve(command: "rails server -p 3000") == .ruby)
        #expect(ProcessIconResolver.resolve(command: "php artisan serve") == .php)
        #expect(ProcessIconResolver.resolve(command: "dotnet watch run") == .dotnet)
        #expect(ProcessIconResolver.resolve(command: "mix phx.server") == .elixir)

        #expect(ProcessIconResolver.resolve(command: "npm run dev") == .npm)
        #expect(ProcessIconResolver.resolve(command: "pnpm run dev") == .pnpm)
        #expect(ProcessIconResolver.resolve(command: "yarn dev") == .yarn)

        #expect(ProcessIconResolver.resolve(command: "vite --port 5173") == .vite)
        #expect(ProcessIconResolver.resolve(command: "next dev -p 3000") == .nextjs)
        #expect(ProcessIconResolver.resolve(command: "webpack serve") == .webpack)
        #expect(ProcessIconResolver.resolve(command: "esbuild src/index.ts --watch") == .esbuild)
    }

    @Test("Strips leading KEY=VALUE assignments and shell wrappers")
    func stripsEnvAndShellWrappers() {
        #expect(ProcessIconResolver.resolve(command: "PORT=3000 NODE_ENV=development npm run dev") == .npm)
        #expect(ProcessIconResolver.resolve(command: "env PORT=4000 pnpm dev") == .pnpm)
        #expect(ProcessIconResolver.resolve(command: "nohup sudo -u appuser zsh -lc \"cd web && PORT=5173 vite\"") == .vite)
        #expect(ProcessIconResolver.resolve(command: "sh -c \"python3.12 -m uvicorn api:app\"") == .python)
    }

    @Test("Handles versioned binaries cleanly without false positives")
    func resolvesVersionedBinaries() {
        #expect(ProcessIconResolver.resolve(command: "/opt/homebrew/bin/python3.12 app.py") == .python)
        #expect(ProcessIconResolver.resolve(command: "/usr/local/bin/postgres16 -D /data") == .postgres)
        #expect(ProcessIconResolver.resolve(command: "/opt/homebrew/opt/postgresql@16/bin/postgres") == .postgres)
        #expect(ProcessIconResolver.resolve(command: "node22 index.mjs") == .node)
        #expect(ProcessIconResolver.resolve(command: "go1.22 serve") == .go)
        #expect(ProcessIconResolver.resolve(command: "php8.3 -S localhost:8080") == .php)
        #expect(ProcessIconResolver.resolve(command: "google-cloud-sdk-tool") == .terminal)
    }

    @Test("Distinguishes package manager scripts vs node_modules/.bin and runner tools")
    func resolvesNodeModulesBinAndRunnerTools() {
        #expect(ProcessIconResolver.resolve(command: "node /app/node_modules/.bin/vite --port 5173") == .vite)
        #expect(ProcessIconResolver.resolve(command: "node /app/node_modules/vite/bin/vite.js") == .vite)
        #expect(ProcessIconResolver.resolve(command: "./node_modules/.bin/next dev") == .nextjs)
        #expect(ProcessIconResolver.resolve(command: "npx next dev") == .nextjs)
        #expect(ProcessIconResolver.resolve(command: "npx vite") == .vite)
        #expect(ProcessIconResolver.resolve(command: "node /usr/local/lib/node_modules/npm/bin/npm-cli.js run dev") == .npm)
        #expect(ProcessIconResolver.resolve(command: "pnpm exec webpack --watch") == .webpack)
        #expect(ProcessIconResolver.resolve(command: "pnpm run next") == .pnpm)
    }

    @Test("Resolves databases, storage, infrastructure, and Docker service names")
    func resolvesDatabasesInfraAndDockerServices() {
        #expect(ProcessIconResolver.resolve(command: "postgres -D /var/lib/postgresql/data") == .postgres)
        #expect(ProcessIconResolver.resolve(command: "mariadbd --port=3306") == .mysql)
        #expect(ProcessIconResolver.resolve(command: "mongod --dbpath /data/db") == .mongodb)
        #expect(ProcessIconResolver.resolve(command: "valkey-server --port 6379") == .redis)
        #expect(ProcessIconResolver.resolve(command: "clickhouse-server --config=/etc/clickhouse/config.xml") == .clickhouse)
        #expect(ProcessIconResolver.resolve(command: "./start-minio.sh") == .minio)
        #expect(ProcessIconResolver.resolve(command: "nginx -g 'daemon off;'") == .nginx)
        #expect(ProcessIconResolver.resolve(command: "caddy run") == .caddy)
        #expect(ProcessIconResolver.resolve(command: "traefik --api.insecure=true") == .traefik)
        #expect(ProcessIconResolver.resolve(command: "cloudflared tunnel run dev") == .tunnel)
        #expect(ProcessIconResolver.resolve(command: "kubectl port-forward svc/api 8080:80") == .kubernetes)

        #expect(ProcessIconResolver.resolve(command: "docker-entrypoint.sh", composeServiceName: "postgres-db", isDocker: true) == .postgres)
        #expect(ProcessIconResolver.resolve(command: nil, composeServiceName: "redis-cache", isDocker: true) == .redis)
        #expect(ProcessIconResolver.resolve(command: nil, composeServiceName: "minio", isDocker: true) == .minio)
        #expect(ProcessIconResolver.resolve(command: nil, composeServiceName: "worker", isDocker: true) == .docker)
    }

    @Test("Resolves app bundle and terminal/docker fallbacks")
    func resolvesFallbacks() {
        #expect(
            ProcessIconResolver.resolve(
                command: "/Applications/Cursor.app/Contents/MacOS/Cursor",
                processName: "Cursor",
                executablePath: "/Applications/Cursor.app/Contents/MacOS/Cursor"
            ) == .app
        )
        #expect(
            ProcessIconResolver.resolve(
                command: "/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python -m http.server",
                processName: "Python",
                executablePath: "/Library/Frameworks/Python.framework/Versions/3.12/Resources/Python.app/Contents/MacOS/Python"
            ) == .python
        )
        #expect(
            ProcessIconResolver.resolve(
                command: "/usr/local/bin/custom-daemon --serve",
                processName: "custom-daemon",
                isDocker: false
            ) == .terminal
        )
        #expect(
            ProcessIconResolver.resolve(
                command: "/usr/local/bin/custom-daemon --serve",
                processName: "custom-daemon",
                isDocker: true
            ) == .docker
        )
    }
}
