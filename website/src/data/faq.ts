export interface FaqItem {
  question: string;
  answer: string;
  linkHref?: string;
  linkLabel?: string;
}

export const faqItems: FaqItem[] = [
  {
    question: 'Does Porthole require root (sudo) or Full Disk Access?',
    answer:
      'No. Porthole inspects your user-owned processes, listening ports, Git worktrees, and Docker CLI state using standard macOS APIs without requiring sudo or Full Disk Access.',
  },
  {
    question: 'How do I capture logs from a server already running in another terminal?',
    answer:
      'Select the process in Porthole Console and choose Relaunch Supervised. Porthole restarts the process under its supervisor so it can stream live stdout directly into the console and menu bar log drawer. For Node or npm scripts where you also want stderr in the same stream, append 2>&1 to the saved launch command.',
  },
  {
    question: 'Which databases does the Databases (DB) tab recognize automatically?',
    answer:
      'Porthole automatically detects 25+ engines across both local host processes and Docker, OrbStack, or Lima containers—including PostgreSQL (and PostGIS, pgvector, TimescaleDB), MySQL, MariaDB, Redis, Valkey, KeyDB, Dragonfly, Memcached, MongoDB, ClickHouse, MinIO, CockroachDB, InfluxDB, Qdrant, Meilisearch, Typesense, SurrealDB, DuckDB, Cassandra, Neo4j, etcd, Elasticsearch, and OpenSearch. Recognition uses host binary names, container image/service tokens, and standard database ports with zero manual setup.',
  },
  {
    question: 'How does Git worktree grouping work?',
    answer:
      'Porthole resolves each listening process back to its working directory and parent runner, detects the Git repository and active branch or worktree, and groups sibling servers together. That makes it easy to tell apart localhost:5173 on main from localhost:5174 on an AI agent worktree.',
    linkHref: '/guides/git-worktree-local-servers/',
    linkLabel: 'Read the Git worktree guide',
  },
  {
    question: 'What does "Copy for AI" do, and which agents are supported?',
    answer:
      'Copy for AI formats your selected log lines, errors, process metadata, and port context into clean Markdown ready to paste anywhere. You can also launch the exported context directly with an installed Claude Code, Codex, Gemini CLI, or OpenCode CLI.',
    linkHref: '/guides/ai-agent-log-context/',
    linkLabel: 'See how AI log export works',
  },
  {
    question: 'How do I save running servers as a project and start them all together?',
    answer:
      'Select one or multiple live processes in the Porthole Console sidebar, right-click, and choose Create Project from Selection… (or Add to Project). Porthole prefills each launch command, working directory, and port for you. Once saved, the project appears in both Porthole Console and the menu bar Dev tab, where you can start or stop the entire project together—or control individual processes—in one click.',
  },
  {
    question: 'Can I import my existing mprocs.yaml project setup?',
    answer:
      'Yes. Porthole supports importing and exporting saved project configurations as mprocs.yaml, so you can share local dev stacks with teammates or migrate existing multi-process setups in seconds.',
  },
  {
    question: 'Does Porthole collect telemetry or send my logs to any server?',
    answer:
      'Never. Porthole is 100% local and open source. There are no accounts, no analytics SDKs, and no background network calls—log parsing, JSON/SQL highlighting, and Notes storage happen entirely on your Mac.',
  },
  {
    question: 'What macOS version is required?',
    answer:
      'Porthole requires macOS 14 (Sonoma) or later and is built natively with Swift 6 and SwiftUI. The menu bar utility stays responsive in the background even when the Console window is closed.',
  },
  {
    question: 'How do I open Porthole if macOS Gatekeeper warns on first launch?',
    answer:
      'Early open-source releases (v0.1.0) are ad-hoc signed. If macOS displays an unidentified developer prompt, open System Settings → Privacy & Security and click Open Anyway, or run xattr -cr /Applications/Porthole.app once in Terminal. You can also build directly from source with ./scripts/bundle-app.sh.',
  },
  {
    question: 'How do I uninstall Porthole?',
    answer:
      'Quit Porthole from the menu bar and drag Porthole.app from /Applications to the Trash. If you installed via Homebrew, run brew uninstall --cask --zap porthole to remove preferences and local saved state cleanly.',
  },
];
