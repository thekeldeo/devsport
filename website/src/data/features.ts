export interface FeatureTab {
  id: string;
  title: string;
  subtitle: string;
  badge: string;
  description: string;
  highlights: string[];
  guideHref?: string;
  guideLabel?: string;
  image?: string;
  imageAlt: string;
}

export const featureTabs: FeatureTab[] = [
  {
    id: 'ports-worktrees',
    title: 'Ports & worktrees',
    subtitle: 'Active TCP ports grouped by Git repo and branch.',
    badge: 'MENU BAR POPOVER',
    description:
      'See every listening port across Dev, Databases, Docker, and Other tabs without running lsof. Porthole resolves the parent runner, repository, and Git worktree automatically—so you can open the folder in your editor, Terminal, or Finder, or stop and restart a server in one click.',
    highlights: [
      'Groups parallel Git worktrees (main, feat/*, agent branches)',
      'Instant Dev, Databases, Docker, and Other category tabs',
      'Open in Editor, Terminal, or Finder; stop or restart from the menu bar',
    ],
    guideHref: '/guides/find-process-on-port-mac/',
    guideLabel: 'Guide: Find & manage localhost ports on macOS',
    image: '/images/shot-menubar-worktrees.png',
    imageAlt: 'Porthole menu bar popover showing active ports grouped by Git worktree',
  },
  {
    id: 'databases-tab',
    title: 'Databases tab',
    subtitle: 'Local and Docker databases auto-detected in one dedicated view.',
    badge: 'AUTO DB RECOGNITION',
    description:
      'Porthole automatically recognizes 25+ database engines—PostgreSQL, MySQL, MariaDB, Redis, Valkey, MongoDB, ClickHouse, Qdrant, Meilisearch, MinIO, Elasticsearch, and more—whether running locally via Homebrew or inside Docker, OrbStack, or Lima. Every data store lands in the dedicated DB tab automatically, keeping your Dev servers clean.',
    highlights: [
      'Detects host binaries, Docker images, Compose services, and standard DB ports (:5432, :3306, :6379, :27017, :6333…)',
      'Separates database containers from generic Docker services with zero manual tagging',
      'Inspect database ports, jump straight to container or host logs, and catch port collisions fast',
    ],
    image: '/images/shot-databases-tab.png',
    imageAlt: 'Porthole Databases tab automatically grouping local and Docker database ports',
  },
  {
    id: 'live-console',
    title: 'Live process console',
    subtitle: 'Real-time logs from apps, Docker, files, and Unified Logging.',
    badge: 'PORTHOLE CONSOLE',
    description:
      'Search running macOS processes by port, PID, command, or working directory and sort by CPU or memory. Stream live output from Porthole-supervised apps, Docker containers, readable log files, and macOS Unified Logging—with instant text and severity filters and pauseable auto-scroll.',
    highlights: [
      'Filter by port, PID, process name, command, or path',
      'Retains up to 5,000 entries per target (10,000 across multi-target)',
      'Relaunch Supervised captures output from servers started in another terminal',
    ],
    image: '/images/shot-console-live-logs.png',
    imageAlt: 'Porthole Console streaming live logs with process sidebar and severity filters',
  },
  {
    id: 'notes-ai',
    title: 'Notes & AI export',
    subtitle: 'Inspect JSON/SQL, fold blocks, and hand context to coding agents.',
    badge: 'DEBUGGING & AI',
    description:
      'Expand JSON and SQL directly inside log entries, then press Cmd+Shift+N to append selected lines to the autosaved Notes editor with local syntax highlighting and code folding. Click Copy for AI to format clean log context or open it straight into Claude Code, Codex, Gemini CLI, or OpenCode.',
    highlights: [
      'Local syntax recognition for JSON, SQL, Prisma, Mongoose, Sequelize, TypeORM, and stack traces',
      'One-click Copy for AI or direct launch into Claude Code, Codex, Gemini CLI, and OpenCode',
      'Autosaved Notes editor survives process switches and log clears',
    ],
    guideHref: '/guides/ai-agent-log-context/',
    guideLabel: 'Guide: Hand local server logs to AI coding agents',
    image: '/images/shot-notes-ai-export.png',
    imageAlt: 'Porthole Notes editor with syntax-highlighted JSON, SQL, stack trace, and Copy for AI menu',
  },
  {
    id: 'projects-docker',
    title: 'Saved projects & Start All',
    subtitle: 'Turn running ports into a stack and launch everything in one click.',
    badge: 'ONE-CLICK STACKS',
    description:
      'Select one or multiple live processes in the console sidebar and choose Create Project from Selection to prefill launch commands, working directories, and ports automatically. Start or stop the entire project together from the menu bar Dev tab, import or export mprocs.yaml, and control Docker Compose stacks side by side.',
    highlights: [
      'Save running processes into a reusable project with prefilled commands, folders, and ports',
      'Start All or Stop All from the menu bar Dev tab, or restart individual services',
      'Import and export mprocs.yaml configs and control Docker Compose stacks together',
    ],
    guideHref: '/guides/git-worktree-local-servers/',
    guideLabel: 'Guide: Managing stacks across Git worktrees',
    image: '/images/shot-saved-projects-docker.png',
    imageAlt: 'Porthole Create Project from Selection sheet and Start All project controls',
  },
];
