// Points every install button at the newest release's .zip, so the site never
// needs a redeploy when a version ships. Until the lookup answers, or if it
// fails (offline, rate limited), the buttons keep their static link to the
// releases page, which always works.

const REPO = "taylorle9212/Vocality";
const CACHE_KEY = "vocality-latest-release";
const CACHE_MS = 60 * 60 * 1000;

interface Release {
  version: string;
  url: string;
  bytes: number;
  published: string;
}

interface GitHubRelease {
  tag_name: string;
  published_at: string;
  draft: boolean;
  prerelease: boolean;
  assets: { name: string; browser_download_url: string; size: number }[];
}

function parse(data: GitHubRelease): Release | null {
  if (data.draft || data.prerelease) return null;
  const zip = data.assets.find((a) => /^Vocality-.*\.zip$/.test(a.name));
  if (!zip) return null;
  return {
    version: data.tag_name.replace(/^v/, ""),
    url: zip.browser_download_url,
    bytes: zip.size,
    published: data.published_at,
  };
}

// Unauthenticated GitHub API calls are limited to 60 an hour per IP, so a
// visitor clicking around the site should not spend one per page view.
function readCache(): Release | null {
  try {
    const raw = sessionStorage.getItem(CACHE_KEY);
    if (!raw) return null;
    const { at, release } = JSON.parse(raw) as { at: number; release: Release };
    return Date.now() - at < CACHE_MS ? release : null;
  } catch {
    return null;
  }
}

async function fetchLatest(): Promise<Release | null> {
  const cached = readCache();
  if (cached) return cached;
  const response = await fetch(`https://api.github.com/repos/${REPO}/releases/latest`, {
    headers: { Accept: "application/vnd.github+json" },
  });
  if (!response.ok) return null;
  const release = parse((await response.json()) as GitHubRelease);
  if (release) {
    try {
      sessionStorage.setItem(CACHE_KEY, JSON.stringify({ at: Date.now(), release }));
    } catch {
      // Storage can be disabled; the lookup simply repeats next time.
    }
  }
  return release;
}

function formatSize(bytes: number): string {
  return `${(bytes / 1_000_000).toFixed(1)} MB`;
}

function formatDate(iso: string): string {
  return new Date(iso).toLocaleDateString(undefined, { year: "numeric", month: "short", day: "numeric" });
}

export async function wireInstallButtons(): Promise<void> {
  const buttons = document.querySelectorAll<HTMLAnchorElement>("[data-install]");
  const metas = document.querySelectorAll<HTMLElement>("[data-release-meta]");
  if (buttons.length === 0) return;

  let release: Release | null = null;
  try {
    release = await fetchLatest();
  } catch {
    release = null;
  }
  if (!release) return;

  for (const button of buttons) {
    button.href = release.url;
    button.setAttribute("download", "");
    const label = button.querySelector<HTMLElement>("[data-install-label]");
    if (label) label.textContent = `Install v${release.version}`;
  }

  const notesUrl = `https://github.com/${REPO}/releases/tag/v${release.version}`;
  for (const meta of metas) {
    meta.replaceChildren(
      Object.assign(document.createElement("span"), { className: "release-dot" }),
      `Latest release · ${formatDate(release.published)} · ${formatSize(release.bytes)} · `,
      Object.assign(document.createElement("a"), { href: notesUrl, textContent: "Release notes" }),
    );
    meta.hidden = false;
  }
}
