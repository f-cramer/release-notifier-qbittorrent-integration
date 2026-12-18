# Release Notifier qBittorrent Integration

This tool monitors a directory for HTML files (e.g., from release notifications), extracts magnet links based on configurable filters, and automatically adds them to qBittorrent. It can also download videos (m3u8 playlists and YouTube) and their thumbnails from notification files.

## Features

- **Directory Monitoring**: Monitors a folder for new files, every `interval`.
- **HTML Parsing**: Uses `scraper` (based on `html5ever`) to extract magnet links from `<li>` elements.
- **Flexible Filters**: Filtering by multiple terms (AND-linked within a filter) with optional case sensitivity.
- **qBittorrent Integration**: Automatic login and adding of torrents via the Web API.
- **Video Downloads**: For files whose name matches `videos.files`, the links are identified by their link text (see `videos.links`). YouTube links are downloaded via [yt-dlp](https://github.com/yt-dlp/yt-dlp) and m3u8 playlists via [N_m3u8DL-RE](https://github.com/nilaoda/N_m3u8DL-RE). The thumbnail is only downloaded if the video link can be handled by one of them; entries with other video links are skipped. Both are stored in the configured video directory and named after the `<h4>` heading of the entry (without a leading date `YYYY-MM-DD` or `YYYY-MM-DD - `, without everything from the first `|` on and without characters that are invalid in file names). Failed downloads are logged.
- **Name Generation**: `videos.names` removes terms from the file name and adds prefixes and suffixes to it based on filters on the full heading, so that information behind the `|` is not lost.
- **Email Notifications**: Problems are optionally reported by email (SMTP) instead of the log.
- **Dry Run**: `--dry-run <file>` shows what a file would result in, without downloading or archiving anything.
- **Health Check**: `--health-check <max age>` (e.g. `1h`) fails if the running instance has not started or finished a run within that time. It reads a timestamp from the temporary directory and needs no `config.yml`.
- **Archiving**: Processed files are moved to an archive directory.
- **Cleanup**: Automatic deletion of old files from the archive after a configurable retention period.

## Configuration (`config.yml`)

Create a `config.yml` in the project directory:

```yaml
path: /home/user/notifier    # Directory containing the files to process
interval: 1m                 # optional, waited between two runs (default: 1m)
archive:
  path: /home/user/archive   # Directory for processed files
  retention_period: 7d         # optional, retention period (e.g., 7d, 24h); formerly retentionPeriod, still accepted

qbittorrent:
  url: http://localhost:8080/
  username: admin
  password: your_password

logging:
  level: info                  # trace, debug, info, warn, error

filters:
  - terms: ["Hello", "c376"] # Matches entries containing BOTH terms
    case_sensitive: false
  - terms: ["World", "BO0"]
    case_sensitive: true

videos:                        # optional
  path: /home/user/videos      # Target directory for thumbnails and videos
  staging_path: /home/user/staging  # optional, videos are downloaded here first
  files:                       # Applied to the file name, not to the file content
    - terms: ["TabletopTactics"]
  links:                       # Applied to the link texts below each <h4> heading
    thumbnail:                 # First matching link is downloaded as thumbnail
      - terms: ["Thumbnail"]
    video:                     # First matching link is passed to a downloader
      - terms: ["Video"]
  names:                       # optional, builds the file name from the <h4> heading
    strip:                     # Removed from the name (all occurrences, ASCII case is ignored)
      - "**NEW CODEX!!**"
    affixes:                   # Applied to the full heading, including the part behind the "|"
      - terms: ["Codex Review"]
        suffix: " - Codex Review"
      - terms: ["Battle Report"]
        prefix: "Batrep - "
  downloaders:                 # optional, all entries have defaults
    hls:                       # Used for video links whose path ends with .m3u8
      executable: N_m3u8DL-RE  # default: N_m3u8DL-RE from PATH
      arguments: ["-M", "format=mp4"]  # default: none
    youtube:
      executable: yt-dlp       # default: yt-dlp from PATH
      arguments: ["--merge-output-format", "mp4"]  # default: none
      hosts: ["youtube.com", "youtu.be", "youtube-nocookie.com"]  # default, subdomains included
      update_interval: 1d      # optional, runs "yt-dlp --update" at startup and then after each interval (default: no updates)
    retries: 2                 # default, additional attempts if a video download fails
    retry_delay: 30s           # default, waited before each additional attempt

email:                         # optional, without it problems are only logged
  host: smtp.example.com       # SMTP server
  port: 465                    # 587 uses STARTTLS, all other ports use TLS from the start
  username: user               # SMTP login
  password: your_password
  from: notifier@example.com   # optional, sender address (default: username)
  to: you@example.com          # Recipient address
```

Environment variables starting with `APP_` override the values of the `config.yml`, which is still required. The rest of the name is the key in any case, with `__` between the keys of nested values: `APP_INTERVAL=5m` sets `interval`, `APP_QBITTORRENT__PASSWORD` sets `qbittorrent.password` and `APP_VIDEOS__STAGING_PATH` sets `videos.staging_path`. Elements of lists are addressed by an index in brackets, e.g. `APP_VIDEOS__DOWNLOADERS__HLS__ARGUMENTS[0]=--no-log` and `APP_FILTERS[0]__TERMS[0]=Hello`; the variables are merged with a list from the `config.yml` element by element, so set a list either in the file or in variables only. A shell started in between, e.g. by an entrypoint script of your own, may drop variables with brackets in their names without a warning; Docker Compose passes them on. `APP_ARCHIVE__RETENTION_PERIOD` sets `archive.retention_period`; the former spelling `retentionPeriod` cannot be set by a variable, and if the `config.yml` still uses it, setting the variable as well fails with a duplicate field. A variable for a section that the `config.yml` does not contain creates it, so all its required values must then be set as well.

The file name of an entry is built in this order: the leading date and everything from the first `|` on are removed from the `<h4>` heading, then every term of `names.strip` is removed from the rest, and finally the affixes of all `names.affixes` whose filter matches the **full** heading are added — the prefixes in front and the suffixes behind, both in the order of the configuration and without a separator, so that the separator is part of the configured value. Characters that are invalid in file names are removed at the end. If nothing is left of the heading itself, the entry is reported as a problem and the affixes are dropped with it.

With the configuration above, `2026-09-19 - Space Marines | Warhammer 40k Codex Review` becomes `Space Marines - Codex Review` and `2026-09-19 - **NEW CODEX!!** Space Marines vs Orks | Warhammer 40k Battle Report` becomes `Batrep - Space Marines vs Orks`.

A failed video download is repeated `downloaders.retries` times, with `downloaders.retry_delay` between the attempts, which covers temporary failures like a network hiccup or throttling. This applies to the video download only, not to the thumbnail and not to the update of yt-dlp. A download that still fails afterwards is reported as a problem; the notification file is archived either way, so it is not retried in a later run.

N_m3u8DL-RE is always called with `--save-dir`, `--save-name` and `--auto-select`; with `videos.staging_path` also with `--tmp-dir`, set to the `tmp` directory inside the staging directory of the video, unless its `arguments` contain `--tmp-dir`.

Without `videos.staging_path`, the downloaders write directly into `videos.path`, including intermediate files: N_m3u8DL-RE, for example, stores each track as a file of its own there before it muxes them. With `videos.staging_path`, each video is downloaded into a directory of its own below it (named after the video), which is emptied before each attempt. Only after a successful download are its files moved to `videos.path` and the directory removed, so that e.g. a directory synchronized to the cloud sees the finished files only. Between two mounts the files are moved by copying and deleting them. If a file of that name already exists in `videos.path`, nothing is moved and the download stays in the staging directory; a failed download is removed from it. The thumbnail is always written directly into `videos.path`.

yt-dlp is always called with `--no-playlist`, `--no-progress`, `--paths` and `--output`. It needs [ffmpeg](https://ffmpeg.org/) to merge video and audio. Members-only videos or a "Sign in to confirm you're not a bot" error require cookies (e.g. `arguments: ["--cookies", "/path/to/cookies.txt"]`). Keep yt-dlp up to date, as YouTube changes frequently, e.g. with `update_interval`. The update runs between two processing runs, never during a download, and a failed update is reported like other problems. `--update` only works for the standalone binaries from the yt-dlp releases; if yt-dlp was installed via pip or a package manager, update it there instead.

If `email` is configured, problems (e.g. a video entry without a usable video link, a failed download, a file that could not be processed or an unreachable qBittorrent) are sent by email instead of being logged; the problems of one notification file are combined into one email, as are the files of one run that could not be processed. If sending fails, the error and the problems are logged.

## Installation & Execution

1. **Install Rust**: Ensure Rust and Cargo are installed.
2. **Clone & Build**:
   ```bash
   cargo build --release
   ```
3. **Run**:
   ```bash
   cargo run
   ```

## Docker

The image `ghcr.io/f-cramer/release-notifier-qbittorrent-integration:latest` is built for `linux/amd64` only and contains the tool together with `yt-dlp`, `N_m3u8DL-RE` (v0.6.0-beta) and `ffmpeg`. It reads the `config.yml` from `/config`.

```yaml
services:
  notifier:
    image: ghcr.io/f-cramer/release-notifier-qbittorrent-integration:latest
    restart: unless-stopped
    user: "1000:1000"          # otherwise the files in /data are owned by root
    volumes:
      - ./config:/config:ro
      - ./data:/data
```

`./config` holds the `config.yml`; `./data` and `./config` must exist and be readable (`./data` writable) for the user from `user:`, because Docker creates missing bind-mount directories as root.

The paths in `config.yml` are the paths inside the container, e.g. `path: /data/in`, `archive.path: /data/archive` and `videos.path: /data/videos`. The directories may also be separate mounts, e.g. when the input directory is shared with the container that writes the notification files; between two mounts a processed file is archived by copying and deleting it instead of renaming it.

The image downloads videos into `/var/cache/release-notifier/staging` by default, a directory inside the container that is writable for any user: the environment variable `RELEASE_NOTIFIER_STAGING_PATH`, which the image sets to this directory, is used as `videos.staging_path` if the `config.yml` sets none. A `staging_path` in the `config.yml` takes precedence. Its content is lost when the container is recreated, and a download needs space there until it is moved to `videos.path`; for a separate volume, mount one with a `.keep` file in it, e.g. `./cache:/var/cache/release-notifier`.

N_m3u8DL-RE then keeps its temporary files in the staging directory as well. Only disable its log files, which would otherwise pile up next to the executable inside the container:

```yaml
videos:
  downloaders:
    hls:
      arguments: ["--no-log", "-M", "format=mp4"]
```

Without staging (the variable set to an empty value under `environment:`), N_m3u8DL-RE creates its temporary directory in the working directory `/config`, which is mounted read-only, so every download fails with "Read-only file system". Then set `--tmp-dir`, e.g. to `/var/cache/release-notifier/tmp`, but not to `/tmp` or a mount point: after a download, N_m3u8DL-RE deletes the temporary directory and then every parent directory that is empty, and fails with exit status 1 if one of them cannot be deleted, before it muxes the tracks. `/var/cache/release-notifier` contains a `.keep` file, so it is never empty and stops the deletion.

yt-dlp writes a cookies file back on exit, so it must not be in the read-only `/config`; use a writable volume instead, e.g. `arguments: ["--cookies", "/data/cookies.txt"]`.

For a dry run, put the file to check into `./config` as well and run:

```bash
docker compose run --rm notifier --dry-run <file>
```

Set `downloaders.youtube.update_interval` (e.g. `1d`) to keep the shipped `yt-dlp` up to date in the running container. An update is lost when the container is recreated and runs again at startup. The image also contains `deno`, the JavaScript runtime that yt-dlp needs for YouTube.

The image has a health check, `--health-check 1h`: the container becomes unhealthy when the tool has neither started nor finished a run for an hour, e.g. because a download hangs. The tool records the time before and after each run, so the maximum age must exceed both the `interval` and the longest run, including all downloads of a file. For a longer `interval` or longer downloads, override it:

```yaml
    healthcheck:
      test: ["CMD", "release-notifier-qbittorrent-integration", "--health-check", "3h"]
```

Docker Compose only shows the status (e.g. in `docker ps`); it does not restart an unhealthy container.

`docker build -t release-notifier .` builds the image locally.

## Dry Run

```bash
release-notifier-qbittorrent-integration --dry-run "2026-09-19 - 2 new videos"
```

Reads the given file with the current `config.yml` and prints which magnet links the filters
find, which video entries are recognized, which file name each entry would get and which
command would download it. Nothing is downloaded, archived or sent to qBittorrent, and no
directory is created — useful for developing `filters`, `videos.links` and `videos.names`.

The `videos.files` filter is reported but not obeyed, so that the entries of a renamed or
copied file can be checked as well.

## Development

### Run Tests
```bash
cargo test
```
