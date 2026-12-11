// On-device health history. Everything stays in this browser's localStorage on the phone:
// there is no server. The band only sends records it has not delivered before, so the page
// keeps what it received in order to show today's totals and the last week.

import { DATA, SLEEP_STAGE } from "./protocol/health.js";

const KEY = "tether.health.v1";
const DETAIL_KEY = "tether.sleepdetail.v1";
const DAY = 86_400_000;
const KEEP_BINS_DAYS = 14;  // raw one-minute bins (needed to de-duplicate replays)
const KEEP_DAYS = 120;      // folded day totals
// Stress and blood oxygen exist only when they're measured, so the latest one may be weeks old.
const KEEP_READING_DAYS = 120;
const KEEP_DETAIL_NIGHTS = 30; // raw sleep sensor data, about 20 KB a night
const MAX_IMPORT_NIGHTS = 31;
const pad = (n) => String(n).padStart(2, "0");

export function localDayKey(ms) {
  const d = new Date(ms);
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
}
export function dayKeyOffset(now, daysBack) {
  const d = new Date(now);
  d.setHours(12, 0, 0, 0);
  d.setDate(d.getDate() - daysBack);
  return localDayKey(d.getTime());
}

const emptyData = () => ({
  version: 1,
  bins: {},          // start ms -> [count, walk, run, distanceM, kcal, durationMs]
  days: {},          // "YYYY-MM-DD" -> { steps, distance, calories, active } for pruned bins
  heartRate: null,   // { value, min, max, at }
  stress: null,      // { value, min, max, at }
  spo2: null,        // { value, at }
  episodes: [],      // sleep: { id, start, end, score }
  stages: [],        // sleep stages: { sleepId, start, end, kind }
  lastSync: null,
});

export class HealthStore {
  constructor(storage = globalThis.localStorage) {
    this.storage = storage;
    this.data = this.load();
  }

  load() {
    try {
      const raw = this.storage && this.storage.getItem(KEY);
      if (!raw) return emptyData();
      const parsed = JSON.parse(raw);
      return parsed && parsed.version === 1 ? { ...emptyData(), ...parsed } : emptyData();
    } catch {
      return emptyData();
    }
  }

  save() {
    try { this.storage && this.storage.setItem(KEY, JSON.stringify(this.data)); } catch { /* storage full or blocked */ }
  }

  clear() {
    this.data = emptyData();
    try { this.storage && this.storage.removeItem(KEY); this.storage && this.storage.removeItem(DETAIL_KEY); } catch { /* ignore */ }
  }

  get isEmpty() {
    const d = this.data;
    return !Object.keys(d.bins).length && !Object.keys(d.days).length && !d.heartRate && !d.episodes.length && !d.spo2 && !d.stress;
  }

  markSynced(now = Date.now()) { this.data.lastSync = now; this.save(); }

  // --- steps ---------------------------------------------------------------
  addStepBins(bins, now = Date.now()) {
    let added = 0;
    for (const b of bins) {
      if (!(b.start > 946684800000) || b.start > now + 5 * 60_000) continue;
      const key = String(b.start);
      if (!(key in this.data.bins)) added++;
      this.data.bins[key] = [b.count, b.walk, b.run, Math.round(b.distance * 100) / 100, Math.round(b.calories * 100) / 100, b.duration];
    }
    this.prune(now);
    this.save();
    return added;
  }

  prune(now) {
    const cutoff = now - KEEP_BINS_DAYS * DAY;
    for (const [key, v] of Object.entries(this.data.bins)) {
      const start = Number(key);
      if (start >= cutoff) continue;
      const day = localDayKey(start);
      const s = this.data.days[day] || (this.data.days[day] = { steps: 0, distance: 0, calories: 0, active: 0 });
      s.steps += v[0]; s.distance += v[3]; s.calories += v[4]; s.active += v[5];
      delete this.data.bins[key];
    }
    const dayCutoff = localDayKey(now - KEEP_DAYS * DAY);
    for (const day of Object.keys(this.data.days)) if (day < dayCutoff) delete this.data.days[day];
    const sleepCutoff = now - KEEP_BINS_DAYS * DAY;
    this.data.episodes = this.data.episodes.filter((e) => e.end >= sleepCutoff);
    this.data.stages = this.data.stages.filter((s) => s.end >= sleepCutoff);
  }

  /** { steps, distance (m), calories (kcal), activeMinutes } for a local day key. */
  daySummary(day) {
    const out = { steps: 0, distance: 0, calories: 0, activeMinutes: 0, hasData: false };
    let activeMs = 0;
    for (const [key, v] of Object.entries(this.data.bins)) {
      if (localDayKey(Number(key)) !== day) continue;
      out.steps += v[0]; out.distance += v[3]; out.calories += v[4]; activeMs += v[5];
      out.hasData = true;
    }
    const folded = this.data.days[day];
    if (folded) {
      out.steps += folded.steps; out.distance += folded.distance; out.calories += folded.calories;
      activeMs += folded.active; out.hasData = true;
    }
    out.activeMinutes = Math.min(1440, Math.floor(activeMs / 60_000));
    return out;
  }

  /** Last `days` days, oldest first: [{ day, steps, hasData }]. */
  recentDays(now = Date.now(), days = 7) {
    const out = [];
    for (let i = days - 1; i >= 0; i--) {
      const day = dayKeyOffset(now, i);
      const s = this.daySummary(day);
      out.push({ day, steps: s.steps, hasData: s.hasData });
    }
    return out;
  }

  // --- vitals ----------------------------------------------------------------
  /**
   * Merges heart rate, stress, SpO2 and sleep records, keeping the newest reading of each.
   * Unlike Fit3-App, readings older than a day count: a real Fit3 held only six stress and
   * blood oxygen readings, all measured by hand weeks earlier, and a 24-hour cut hid them all.
   */
  addVitals(samples, now = Date.now()) {
    let changed = false;
    for (const s of samples) {
      const at = s.at;
      if (at == null) continue;
      if (s.type === DATA.SLEEP) {
        changed = this.addSleepEpisode(s, now) || changed;
        continue;
      }
      if (at < now - KEEP_READING_DAYS * DAY || at > now + 5 * 60_000) continue;
      if (s.type === DATA.HEART_RATE) {
        const ok = (v) => v != null && v >= 25 && v <= 250;
        if (ok(s.value) && (!this.data.heartRate || this.data.heartRate.at <= at)) {
          this.data.heartRate = { value: s.value, min: ok(s.min) ? s.min : null, max: ok(s.max) ? s.max : null, at };
          changed = true;
        }
      } else if (s.type === DATA.STRESS) {
        const ok = (v) => v != null && v >= 0 && v <= 100;
        if (ok(s.value) && (!this.data.stress || this.data.stress.at <= at)) {
          this.data.stress = { value: s.value, min: ok(s.min) ? s.min : null, max: ok(s.max) ? s.max : null, at };
          changed = true;
        }
      } else if (s.type === DATA.SPO2) {
        if (s.value != null && s.value >= 50 && s.value <= 100 && (!this.data.spo2 || this.data.spo2.at <= at)) {
          this.data.spo2 = { value: s.value, at };
          changed = true;
        }
      }
    }
    if (changed) this.save();
    return changed;
  }

  addSleepEpisode(s, now) {
    if (s.start == null || s.end == null || !validSpan(s.start, s.end, now)) return false;
    const id = s.uuid || `${s.start}:${s.end}`;
    const existing = this.data.episodes.find((e) => e.id === id);
    if (existing) {
      if (s.score != null && s.score <= 100) existing.score = s.score;
      return true;
    }
    this.data.episodes.push({ id, start: s.start, end: s.end, score: s.score != null && s.score <= 100 ? s.score : null });
    this.data.episodes.sort((a, b) => a.start - b.start);
    return true;
  }

  /**
   * Adds nights brought over from another copy of Tether: [{ start, end }] in Unix ms.
   * Returns how many were new. The band sends each night only once, to whichever copy syncs first.
   */
  importSleep(nights, now = Date.now()) {
    let added = 0;
    for (const n of (Array.isArray(nights) ? nights : []).slice(0, MAX_IMPORT_NIGHTS)) {
      if (!n || !Number.isFinite(n.start) || !Number.isFinite(n.end) || n.end < now - MAX_IMPORT_NIGHTS * DAY) continue;
      const before = this.data.episodes.length;
      const overlaps = this.data.episodes.some((e) => e.start < n.end && e.end > n.start);
      if (!overlaps && this.addSleepEpisode({ start: n.start, end: n.end, score: null, uuid: null }, now) &&
          this.data.episodes.length > before) added++;
    }
    if (added) this.save();
    return added;
  }

  /**
   * Keeps a night's raw sleep sensor data (type 139) exactly as the band sent it, in its own
   * storage key so the main record stays small. Returns false if it couldn't be stored, in which
   * case the batch must not be confirmed to the band.
   */
  addSleepDetail(payload, info = {}, now = Date.now()) {
    if (!this.storage) return false;
    let all = {};
    try { all = JSON.parse(this.storage.getItem(DETAIL_KEY) || "{}") || {}; } catch { all = {}; }
    const at = Number.isFinite(info.at) ? info.at : now;
    all[info.uuid || `at${at}`] = { sleepId: info.sleepId || null, at, data: toBase64(payload) };
    const keep = Object.entries(all).sort((a, b) => b[1].at - a[1].at).slice(0, KEEP_DETAIL_NIGHTS);
    try { this.storage.setItem(DETAIL_KEY, JSON.stringify(Object.fromEntries(keep))); return true; }
    catch { return false; }
  }

  sleepDetails() {
    try { return JSON.parse(this.storage.getItem(DETAIL_KEY) || "{}") || {}; } catch { return {}; }
  }

  addSleepStages(stages, now = Date.now()) {
    let changed = false;
    for (const st of stages) {
      if (!validSpan(st.start, st.end, now)) continue;
      if (this.data.stages.some((x) => x.sleepId === st.sleepId && x.start === st.start && x.end === st.end)) continue;
      this.data.stages.push({ sleepId: st.sleepId, start: st.start, end: st.end, kind: st.kind });
      changed = true;
    }
    if (changed) { this.data.stages.sort((a, b) => a.start - b.start); this.save(); }
    return changed;
  }

  /** Most recent night with sleep data: { day, minutes, score, stages|null, start, end }. */
  latestSleep() {
    const eps = this.data.episodes;
    if (!eps.length) return null;
    const day = localDayKey(eps[eps.length - 1].end);
    const night = eps.filter((e) => localDayKey(e.end) === day);
    const minutes = Math.round(sleepDurationMs(night, this.data.stages) / 60_000);
    const complete = night.every((e) => completeStages(e, this.data.stages));
    let stages = null;
    if (complete) {
      stages = { deep: 0, light: 0, rem: 0, awake: 0 };
      for (const e of night) for (const st of stagesFor(e, this.data.stages)) {
        const mins = (st.end - st.start) / 60_000;
        if (st.kind === SLEEP_STAGE.DEEP) stages.deep += mins;
        else if (st.kind === SLEEP_STAGE.LIGHT) stages.light += mins;
        else if (st.kind === SLEEP_STAGE.REM) stages.rem += mins;
        else if (st.kind === SLEEP_STAGE.AWAKE) stages.awake += mins;
      }
      for (const k of Object.keys(stages)) stages[k] = Math.round(stages[k]);
    }
    const scored = night.filter((e) => e.score != null);
    return {
      day, minutes, stages,
      score: scored.length ? scored[scored.length - 1].score : null,
      start: Math.min(...night.map((e) => e.start)),
      end: Math.max(...night.map((e) => e.end)),
    };
  }
}

function toBase64(bytes) {
  let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.slice(i, i + 0x8000));
  return btoa(s);
}

// --- sleep helpers (port of Fit3-App Fit3Sleep) ---------------------------------------
function validSpan(start, end, now) {
  return start >= 946684800000 && end > start && end - start <= 36 * 3600_000 && end <= now + 300_000;
}

function stagesFor(ep, stages) {
  return stages
    .filter((s) => s.sleepId === ep.id && s.start < ep.end && s.end > ep.start)
    .map((s) => ({ ...s, start: Math.max(s.start, ep.start), end: Math.min(s.end, ep.end) }));
}

function unionMs(intervals) {
  let end = -Infinity, total = 0;
  for (const [a, b] of intervals.filter(([a, b]) => b > a).sort((x, y) => x[0] - y[0])) {
    total += Math.max(0, b - Math.max(a, end));
    end = Math.max(end, b);
  }
  return total;
}

function completeStages(ep, stages) {
  const rows = stagesFor(ep, stages).sort((a, b) => a.start - b.start);
  if (!rows.length) return false;
  const latestEnds = new Map();
  for (const row of rows) {
    for (const [kind, end] of latestEnds) if (kind !== row.kind && end > row.start) return false;
    latestEnds.set(row.kind, Math.max(latestEnds.get(row.kind) ?? -Infinity, row.end));
  }
  if (!rows.every((r) => r.kind >= SLEEP_STAGE.AWAKE && r.kind <= SLEEP_STAGE.REM)) return false;
  return unionMs(rows.map((r) => [r.start, r.end])) === ep.end - ep.start;
}

function sleepDurationMs(episodes, stages) {
  return unionMs(episodes.flatMap((ep) => (completeStages(ep, stages)
    ? stagesFor(ep, stages).filter((s) => s.kind !== SLEEP_STAGE.AWAKE).map((s) => [s.start, s.end])
    : [[ep.start, ep.end]])));
}
