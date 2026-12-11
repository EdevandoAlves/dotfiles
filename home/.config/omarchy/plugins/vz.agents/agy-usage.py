#!/usr/bin/python3
"""Custom Antigravity usage collector for vz.agents.

Fixes the packaged omarchy-agent-usage-agy collector by:
1. Sending a versioned Antigravity User-Agent header so Cloud Code's
   retrieveUserQuotaSummary returns the Gemini 5-hour and weekly buckets
   instead of falling back to the untouched 3P (Claude/GPT) group.
2. Falling back to fetchAvailableModels if retrieveUserQuotaSummary omits
   the Gemini group.
3. Including local prompts, sessions, and token usage from Antigravity 2.0
   (~/.gemini/antigravity) and Antigravity IDE (~/.gemini/antigravity-ide).
"""

import importlib.machinery
import importlib.util
import json
import os
import shutil
import subprocess
import urllib.request
from pathlib import Path

os.environ.setdefault("OMARCHY_PATH", "/usr/share/omarchy")

_ORIG_PATH = "/usr/bin/omarchy-agent-usage-agy"
_loader = importlib.machinery.SourceFileLoader("omarchy_agy_orig", _ORIG_PATH)
_spec = importlib.util.spec_from_loader("omarchy_agy_orig", _loader)
m = importlib.util.module_from_spec(_spec)
_loader.exec_module(m)


def antigravity_user_agent() -> str:
  """Return a versioned Antigravity User-Agent matching the installed app."""
  version_file = Path.home() / ".local" / "share" / "antigravity" / "version"
  try:
    version = version_file.read_text(encoding="utf-8").strip()
  except OSError:
    version = ""
  if not version or any(ch.isspace() for ch in version):
    version = "44.9.1"
  return f"antigravity/{version} linux/amd64"


def patched_post(endpoint, token, body=None):
  base = (os.environ.get("CLOUD_CODE_URL") or m.DEFAULT_CLOUD_CODE_URL).rstrip("/")
  if not base.startswith("https://"):
    base = m.DEFAULT_CLOUD_CODE_URL
  request = urllib.request.Request(
    f"{base}/v1internal:{endpoint}",
    data=json.dumps(body or {}).encode(),
    headers={
      "Authorization": f"Bearer {token}",
      "Content-Type": "application/json",
      "User-Agent": antigravity_user_agent(),
    },
  )
  return m.open_json(request, timeout=8)


_orig_extract_limits = m.extract_limits


def _gemini_bucket_from_models(models_data):
  models = models_data.get("models") if isinstance(models_data, dict) else None
  if not isinstance(models, dict):
    return None
  for model_id, info in models.items():
    if "gemini" not in str(model_id).lower() or not isinstance(info, dict):
      continue
    qi = info.get("quotaInfo") or info.get("quota_info")
    if isinstance(qi, dict) and (qi.get("remainingFraction") is not None or qi.get("remaining_fraction") is not None):
      used_val = m.used(qi)
      if used_val is not None:
        return {"label": "Gemini (5-hour)", "title": "Gemini 5h", "percent": used_val, "resetsAt": m.reset_of(qi)}
  return None


def _extract_group_windows(group, prefix):
  buckets = group.get("buckets")
  if not isinstance(buckets, list):
    return []
  session = weekly = None
  others = []
  for bucket in buckets:
    if not isinstance(bucket, dict):
      continue
    used_val = m.used(bucket)
    if used_val is None:
      continue
    window = str(bucket.get("window") or "").lower()
    bucket_id = str(bucket.get("bucketId") or bucket.get("id") or "").lower()
    name = str(bucket.get("displayName") or bucket.get("name") or "").lower()
    if window == "5h" or "5h" in bucket_id or "five" in name:
      session = (used_val, bucket)
    elif window == "weekly" or "weekly" in bucket_id or "week" in name:
      weekly = (used_val, bucket)
    else:
      others.append((used_val, bucket))

  out = []
  if session is not None:
    val, b = session
    out.append({"label": f"{prefix} (5-hour)", "title": f"{prefix} 5h", "percent": val, "resetsAt": m.reset_of(b)})
  if weekly is not None:
    val, b = weekly
    out.append({"label": f"{prefix} (7-day)", "title": f"{prefix} 7d", "percent": val, "resetsAt": m.reset_of(b)})
  for val, b in others:
    bname = str(b.get("displayName") or b.get("name") or "").strip() or prefix
    out.append({"label": bname, "title": bname, "percent": val, "resetsAt": m.reset_of(b)})
  return out


def _group_prefix(group_name):
  lower = group_name.lower()
  if "claude" in lower or "gpt" in lower:
    return "Claude/GPT"
  if "argon" in lower:
    return "Argon"
  if "gemini" in lower:
    return "Gemini"
  return group_name or "3P"


ARGON_CACHE = Path(os.environ.get("XDG_STATE_HOME") or (Path.home() / ".local" / "state")) / "omarchy" / "agents" / "usage" / "agy-argon-cache.json"


def _cli_quota_allowed():
  # `agy -p` starts an interactive OAuth flow (opening the browser) whenever the
  # CLI itself is not signed in, and the sign-in it keeps can lapse without any
  # outward sign. So the background refresh never calls it by default. After
  # signing `agy` in once (run `agy` in a terminal), opt in with AGY_QUOTA_CLI=1
  # to get the Argon quota; otherwise the last known Argon window is shown.
  return os.environ.get("AGY_QUOTA_CLI") == "1"


def _save_argon_cache(limits):
  argon = [w for w in limits if str(w.get("title", "")).startswith("Argon")]
  if not argon:
    return
  try:
    ARGON_CACHE.parent.mkdir(parents=True, exist_ok=True)
    ARGON_CACHE.write_text(json.dumps(argon), encoding="utf-8")
  except OSError:
    pass


def _cached_argon_windows():
  try:
    cached = json.loads(ARGON_CACHE.read_text(encoding="utf-8"))
  except (OSError, ValueError):
    return []
  return [w for w in cached if isinstance(w, dict) and str(w.get("title", "")).startswith("Argon")]


def _agy_cli_quota_limits():
  if not _cli_quota_allowed():
    return None
  agy_bin = shutil.which("agy") or str(Path.home() / ".local" / "share" / "mise" / "shims" / "agy")
  if not agy_bin or not Path(agy_bin).exists():
    return None
  try:
    proc = subprocess.run(
      [agy_bin, "-p", "/quota", "--output-format", "json"],
      stdin=subprocess.DEVNULL,
      capture_output=True,
      text=True,
      timeout=12,
      check=False,
      # Defense in depth: never let a stray OAuth flow open a real browser.
      env={**os.environ, "BROWSER": "true"},
    )
    if proc.returncode != 0 or not proc.stdout.strip():
      return None
    payload = json.loads(proc.stdout)
  except (OSError, ValueError, subprocess.SubprocessError):
    return None

  cmd = payload.get("command") if isinstance(payload, dict) else None
  data = cmd.get("data") if isinstance(cmd, dict) else None
  groups = data.get("groups") if isinstance(data, dict) else None
  if not isinstance(groups, list) or not groups:
    return None

  # Convert `agy -p /quota` group shape (`name`, `buckets[].id/name`) to extract_limits shape.
  normalized = []
  for g in groups:
    if not isinstance(g, dict):
      continue
    normalized.append({
      "displayName": g.get("name") or g.get("displayName") or "",
      "buckets": g.get("buckets") or [],
    })
  return patched_extract_limits({"groups": normalized})


def patched_extract_limits(data):
  if not isinstance(data, dict) or "error" in data or not m.listed(data, "groups") or not m.listed(data, "buckets"):
    return None
  groups = [g for g in data.get("groups") or [] if isinstance(g, dict)]
  if not groups and data.get("buckets"):
    groups = [{"displayName": "Gemini", "buckets": data["buckets"]}]
  if not groups:
    return []

  gemini = next((g for g in groups if "gemini" in str(g.get("displayName") or "").lower() and "argon" not in str(g.get("displayName") or "").lower()), None)
  if gemini is not None and not m.listed(gemini, "buckets"):
    return None

  other_groups = [g for g in groups if g is not gemini]
  has_extra_groups = bool(other_groups)

  limits = []
  if gemini is not None:
    if has_extra_groups:
      limits.extend(_extract_group_windows(gemini, "Gemini"))
    else:
      for win in _extract_group_windows(gemini, "Gemini"):
        if win["title"] == "Gemini 5h":
          limits.append({"label": "Session (5-hour)", "title": "Session", "percent": win["percent"], "resetsAt": win["resetsAt"]})
        elif win["title"] == "Gemini 7d":
          limits.append({"label": "Weekly (7-day)", "title": "Weekly", "percent": win["percent"], "resetsAt": win["resetsAt"]})
        else:
          limits.append(win)

  for group in other_groups:
    group_name = str(group.get("displayName") or "").strip()
    limits.extend(_extract_group_windows(group, _group_prefix(group_name)))

  return limits


_orig_collect_limits = m.collect_limits


def patched_collect_limits(entries, force):
  result = _orig_collect_limits(entries, force)
  # Prefer `agy -p /quota --output-format json` when live or forced, since it returns
  # the full Gemini 4 (Neon/Hydrogen/3.8), Claude/GPT 3P, and Gemini 4 Argon buckets.
  has_argon = any(w.get("title") == "Argon 7d" for w in result.get("limits") or [])
  if force or not has_argon:
    cli_limits = _agy_cli_quota_limits()
    if cli_limits:
      _save_argon_cache(cli_limits)
      now = m.time.time()
      lead = next((e for e in entries if m.token_fresh(e, now)), entries[0] if entries else None)
      cache = m.limits_cache(lead) if lead else None
      fetched = cache.save(cli_limits, tierLabel=result.get("tierLabel") or "") if cache else m.now_ms()
      result.update(limits=cli_limits, live=True, fetchedAtMs=fetched)
      return result

  # If retrieveUserQuotaSummary ever omitted Gemini, try fetchAvailableModels.
  has_session = any(w.get("title") in ("Session", "Gemini 5h") for w in result.get("limits") or [])
  if result.get("live") and not has_session:
    now = m.time.time()
    fresh = [e for e in entries if m.token_fresh(e, now)]
    for entry in fresh:
      try:
        assist = patched_post("loadCodeAssist", entry["accessToken"])
        models_data = patched_post("fetchAvailableModels", entry["accessToken"], m.project_body(assist))
        session_win = _gemini_bucket_from_models(models_data)
        if session_win:
          limits = [session_win] + [w for w in result.get("limits") or [] if w.get("title") not in ("Session", "Gemini 5h")]
          cache = m.limits_cache(entry)
          fetched = cache.save(limits, tierLabel=result.get("tierLabel") or "") if cache else m.now_ms()
          result.update(limits=limits, fetchedAtMs=fetched)
          break
      except m.HttpError:
        continue
  return result


_collect_limits_inner = patched_collect_limits


def patched_collect_limits(entries, force):
  result = _collect_limits_inner(entries, force)
  limits = list(result.get("limits") or [])
  # Argon's quota is only reported by `agy /quota`, which runs only from an
  # authenticated Antigravity session (see _cli_quota_allowed); in the
  # background refresh, show the last known Argon window instead.
  if limits and not any(str(w.get("title", "")).startswith("Argon") for w in limits):
    limits.extend(_cached_argon_windows())
    result["limits"] = limits
  return result


def _scan_desktop_roots(stats, problems):
  gemini_dir = Path.home() / ".gemini"
  for folder in ("antigravity", "antigravity-ide"):
    app_dir = gemini_dir / folder
    if not app_dir.is_dir():
      continue
    summaries = m.conversation_summaries(app_dir, problems)
    parents = {str(conv): str(parent) for conv, _, parent in summaries if conv and parent}

    def session_of(conversation):
      conv, seen = str(conversation), set()
      while conv in parents and conv not in seen:
        seen.add(conv)
        conv = parents[conv]
      return conv

    for conversation, modified, _ in summaries:
      if conversation:
        stats.add_prompts(stats.today if m.local_day(modified) == stats.today else None, session_of(conversation), 0)

    for transcript in (app_dir / "brain").glob("*/.system_generated/logs/transcript.jsonl"):
      conv_id = transcript.parent.parent.parent.name
      sess = session_of(conv_id)
      try:
        lines = transcript.read_text(encoding="utf-8", errors="ignore").splitlines()
      except OSError:
        problems.append(str(transcript))
        continue
      current = ""
      for line in lines:
        try:
          step = json.loads(line)
        except ValueError:
          continue
        if not isinstance(step, dict):
          continue
        day = m.local_day(step.get("created_at") or step.get("timestamp")) or None
        if step.get("type") == "USER_INPUT" and day:
          stats.add_prompts(day, sess, 1)
        current = m.step_model(step) or m.selected_model(step) or current
        tokens = m.step_tokens(step)
        if tokens and any(tokens):
          stats.add(day, sess, current or "unknown", *tokens, prompts=0)


_orig_local_stats = m.local_stats


def _merge_snapshots(base, extra):
  base["hasLocalStats"] = bool(base.get("hasLocalStats") or extra.get("hasLocalStats"))
  base["todayPrompts"] = base.get("todayPrompts", 0) + extra.get("todayPrompts", 0)
  base["todaySessions"] = base.get("todaySessions", 0) + extra.get("todaySessions", 0)
  base["todayTotalTokens"] = base.get("todayTotalTokens", 0) + extra.get("todayTotalTokens", 0)
  base["totalPrompts"] = base.get("totalPrompts", 0) + extra.get("totalPrompts", 0)
  base["totalSessions"] = base.get("totalSessions", 0) + extra.get("totalSessions", 0)

  tbm = dict(base.get("todayTokensByModel") or {})
  for k, v in (extra.get("todayTokensByModel") or {}).items():
    tbm[k] = tbm.get(k, 0) + v
  base["todayTokensByModel"] = tbm

  extra_days = {d["date"]: d["messageCount"] for d in (extra.get("recentDays") or [])}
  for d in base.get("recentDays") or []:
    d["messageCount"] = d.get("messageCount", 0) + extra_days.get(d["date"], 0)

  dates = sorted(set(base.get("activeDates") or []) | set(extra.get("activeDates") or []))
  base["activeDates"] = dates
  base["activeDays"] = len(dates)

  mu = {k: dict(v) for k, v in (base.get("modelUsage") or {}).items()}
  for model, counts in (extra.get("modelUsage") or {}).items():
    cur = mu.setdefault(model, {"inputTokens": 0, "outputTokens": 0, "cacheReadInputTokens": 0, "cacheCreationInputTokens": 0})
    for field in ("inputTokens", "outputTokens", "cacheReadInputTokens", "cacheCreationInputTokens"):
      cur[field] = cur.get(field, 0) + counts.get(field, 0)
  base["modelUsage"] = mu
  return base


def patched_local_stats(root, problems=None):
  problems = [] if problems is None else problems
  base = _orig_local_stats(root, problems)
  extra_stats = m.Stats()
  _scan_desktop_roots(extra_stats, problems)
  extra_snap = extra_stats.snapshot()
  extra = {
    "hasLocalStats": extra_snap["totalPrompts"] > 0 or bool(extra_stats.sessions) or bool(extra_snap["modelUsage"]),
    **extra_snap,
  }
  return _merge_snapshots(base, extra)


def patched_cached_local_stats(root, max_age):
  gemini_dir = Path.home() / ".gemini"
  sources = [root, gemini_dir / "antigravity", gemini_dir / "antigravity-ide", m.opencode_db(), *m.session_roots()]

  def scan():
    problems = []
    stats = patched_local_stats(root, problems)
    return stats, not problems

  return m.cached_scan(m.AGENT_ID, sources, max_age, scan)


m.post = patched_post
m.extract_limits = patched_extract_limits
m.collect_limits = patched_collect_limits
m.local_stats = patched_local_stats
m.cached_local_stats = patched_cached_local_stats

if __name__ == "__main__":
  m.main()
