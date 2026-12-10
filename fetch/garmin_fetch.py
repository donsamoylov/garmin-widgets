#!/usr/bin/env python3
"""Загрузчик данных Garmin Connect для Garmin Widgets.

Команды (ответ всегда одной строкой JSON в stdout):
  ticket  — вход билетом со страницы Garmin; из stdin JSON {"ticket": ..., "service": ...}
  login   — вход почтой и паролем (запасной, из терминала); из stdin JSON {"email": ..., "password": ...}
  mfa     — код подтверждения; из stdin JSON {"code": ...}
  fetch   — забрать 30 дней и записать shared/data.json
  demo    — записать shared/data.json с примером (без сети и без входа)
  status  — есть ли сохраненный вход
  logout  — убрать сохраненный вход

Пароль в аргументы и переменные окружения не попадает, только stdin.
Токены библиотека кладет в tokens/garmin_tokens.json (0600, папка 0700).
"""
from __future__ import annotations

import json
import math
import os
import random
import sys
import tempfile
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Iterator

DAYS = 30
SUPPORT = Path(os.environ.get("GARMIN_WIDGETS_HOME") or Path.home() / "Library/Application Support/GarminWidgets")
TOKENS = SUPPORT / "tokens"
SHARED = SUPPORT / "shared"          # сюда же смотрит виджет (только чтение)
RAW = SUPPORT / "raw"                # сырые ответы, для разбора формата
CACHE = SUPPORT / "cache"            # прошедшие дни не меняются, второй раз не спрашиваем
MFA_STATE = SUPPORT / "mfa_state.json"
DATA = SHARED / "data.json"


def out(**payload: Any) -> None:
    print(json.dumps(payload, ensure_ascii=False))


def private_dir(path: Path) -> Path:
    path.mkdir(parents=True, exist_ok=True)
    os.chmod(path, 0o700)
    return path


def write_json(path: Path, payload: Any, mode: int = 0o600) -> None:
    """Запись через временный файл: виджет не должен прочитать половину."""
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=path.parent, prefix=".tmp-")
    with os.fdopen(fd, "w") as f:
        json.dump(payload, f, ensure_ascii=False)
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def read_json(path: Path) -> Any:
    try:
        return json.loads(path.read_text())
    except Exception:
        return None


# ---------- разбор ответов Garmin ----------

def num(value: Any) -> float | None:
    if isinstance(value, bool) or value is None:
        return None
    if isinstance(value, (int, float)) and math.isfinite(value):
        return float(value)
    return None


def walk(obj: Any) -> Iterator[dict]:
    if isinstance(obj, dict):
        yield obj
        for v in obj.values():
            yield from walk(v)
    elif isinstance(obj, list):
        for v in obj:
            yield from walk(v)


def find_with(obj: Any, key: str) -> dict | None:
    """Словарь с непустым ключом key; запись основного устройства важнее остальных."""
    found = [d for d in walk(obj) if d.get(key) is not None]
    if not found:
        return None
    primary = [d for d in found if d.get("primaryTrainingDevice")]
    return (primary or found)[0]


def norm_hrv(raw: Any) -> list[dict]:
    items = raw.get("hrvSummaries") if isinstance(raw, dict) else raw
    if isinstance(raw, dict) and items is None and raw.get("hrvSummary"):
        items = [raw["hrvSummary"]]
    days = {}
    for s in items or []:
        if not isinstance(s, dict) or not s.get("calendarDate"):
            continue
        b = s.get("baseline") or {}
        days[s["calendarDate"]] = {
            "date": s["calendarDate"],
            "night": num(s.get("lastNightAvg")),
            "weekly": num(s.get("weeklyAvg")),
            "status": s.get("status"),
            "lowUpper": num(b.get("lowUpper")),
            "balancedLow": num(b.get("balancedLow")),
            "balancedUpper": num(b.get("balancedUpper")),
            "feedback": s.get("feedbackPhrase"),
        }
    return [days[k] for k in sorted(days)]


def norm_load_day(raw: Any, asked: str) -> dict | None:
    holder = find_with(raw, "acuteTrainingLoadDTO")
    if not holder:
        return None
    a = holder["acuteTrainingLoadDTO"]
    acute = num(a.get("dailyTrainingLoadAcute"))
    if acute is None:
        return None
    return {
        "date": holder.get("calendarDate") or asked,
        "acute": acute,
        "chronic": num(a.get("dailyTrainingLoadChronic")),
        "low": num(a.get("minTrainingLoadChronic")),
        "high": num(a.get("maxTrainingLoadChronic")),
        "ratio": num(a.get("dailyAcuteChronicWorkloadRatio")),
        "status": a.get("acwrStatus"),
        "phrase": holder.get("trainingStatusFeedbackPhrase"),
    }


def norm_focus(raw: Any) -> dict | None:
    d = find_with(raw, "monthlyLoadAerobicLow")
    if not d:
        return None

    def part(name: str) -> dict:
        return {
            "value": num(d.get(f"monthlyLoad{name}")),
            "min": num(d.get(f"monthlyLoad{name}TargetMin")),
            "max": num(d.get(f"monthlyLoad{name}TargetMax")),
        }

    return {
        "date": d.get("calendarDate"),
        "anaerobic": part("Anaerobic"),
        "high": part("AerobicHigh"),
        "low": part("AerobicLow"),
        "feedback": d.get("trainingBalanceFeedbackPhrase"),
    }


def norm_status(raw: Any) -> dict:
    result: dict[str, Any] = {}
    holder = find_with(raw, "trainingStatusFeedbackPhrase")
    if holder:
        result["phrase"] = holder.get("trainingStatusFeedbackPhrase")
    vo2 = find_with(raw, "vo2MaxPreciseValue") or find_with(raw, "vo2MaxValue")
    if vo2:
        result["vo2max"] = num(vo2.get("vo2MaxPreciseValue")) or num(vo2.get("vo2MaxValue"))
    return result


def norm_readiness(raw: Any) -> list[dict]:
    """На день несколько пересчетов; как в утреннем отчете, берем утренний, иначе самый ранний."""
    by_day: dict[str, list[dict]] = {}
    for e in raw or []:
        if isinstance(e, dict) and e.get("calendarDate") and num(e.get("score")) is not None:
            by_day.setdefault(e["calendarDate"], []).append(e)
    days = []
    for day in sorted(by_day):
        entries = sorted(by_day[day], key=lambda e: str(e.get("timestamp") or ""))
        morning = [e for e in entries if e.get("inputContext") == "AFTER_WAKEUP_RESET"]
        e = (morning or entries)[0]
        days.append({"date": day, "value": num(e.get("score")), "level": e.get("level")})
    return days


def norm_series(raw: Any, keys: list[str], low_keys: list[str] | None = None) -> list[dict]:
    """Дневной ряд: [{calendarDate, values: {...}}] или плоские записи; ключ берем первый найденный."""
    days = {}
    for e in raw or []:
        if not isinstance(e, dict):
            continue
        day = e.get("calendarDate") or e.get("date")
        flat = {**e, **(e.get("values") if isinstance(e.get("values"), dict) else {})}
        value = next((num(flat.get(k)) for k in keys if num(flat.get(k)) is not None), None)
        if not day or value is None or value < 0:
            continue
        item = {"date": day, "value": value}
        if low_keys:
            low = next((num(flat.get(k)) for k in low_keys if num(flat.get(k)) is not None), None)
            if low is not None:
                item["low"] = low
        days[day] = item
    return [days[k] for k in sorted(days)]


def norm_profile(raw: Any, today: date) -> dict | None:
    """Из профиля нужны только возраст и пол: по ним выбираются справочные нормы."""
    born = next((d.get("birthDate") for d in walk(raw) if isinstance(d.get("birthDate"), str)), None)
    sex = next((d.get("gender") for d in walk(raw) if d.get("gender") in ("MALE", "FEMALE")), None)
    age = None
    if born:
        try:
            b = date.fromisoformat(born[:10])
            age = today.year - b.year - ((today.month, today.day) < (b.month, b.day))
        except ValueError:
            age = None
    if age is None and sex is None:
        return None
    return {"age": age, "sex": sex}


def build(raw: dict[str, Any], today: date, demo: bool = False, errors: dict | None = None) -> dict:
    load_days = {}
    for asked, payload in sorted((raw.get("training_days") or {}).items()):
        day = norm_load_day(payload, asked)
        if day:
            load_days[day["date"]] = day
    status = norm_status(raw.get("training_today"))
    if not status.get("vo2max"):
        status.update({k: v for k, v in norm_status(raw.get("vo2max")).items() if k == "vo2max" and v})
    data = {
        "version": 1,
        "updated": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "demo": demo,
        "from": (today - timedelta(days=DAYS - 1)).isoformat(),
        "to": today.isoformat(),
        "hrv": {"days": norm_hrv(raw.get("hrv"))},
        "load": {"days": [load_days[k] for k in sorted(load_days)]},
        "focus": norm_focus(raw.get("training_today")) or norm_focus(raw.get("load_balance")),
        "status": status,
        "profile": norm_profile(raw.get("profile"), today),
        "metrics": [
            {"key": "readiness", "days": norm_readiness(raw.get("readiness"))},
            {"key": "sleep", "days": norm_series(raw.get("sleep"), ["value", "sleepScore", "overallScore", "score"])},
            {"key": "bodyBattery", "days": norm_series(
                raw.get("body_battery"),
                ["highBodyBattery", "high", "maxBodyBattery", "highest"],
                ["lowBodyBattery", "low", "minBodyBattery", "lowest"])},
            {"key": "restingHR", "days": norm_series(raw.get("heart_rate"), ["restingHR", "restingHeartRate", "value"])},
            {"key": "stress", "days": norm_series(raw.get("stress"), ["overallStressLevel", "avgStressLevel", "value"])},
        ],
        "errors": errors or {},
    }
    return data


# ---------- сеть ----------

def client(email: str | None = None, password: str | None = None, **kw: Any):
    from garminconnect import Garmin
    return Garmin(email, password, **kw)


def cmd_login() -> None:
    creds = json.loads(sys.stdin.read() or "{}")
    private_dir(SUPPORT)
    private_dir(TOKENS)
    g = client(creds.get("email"), creds.get("password"), return_on_mfa=True)
    status, state = g.login()
    if status == "needs_mfa":
        write_json(MFA_STATE, state)
        out(status="needs_mfa")
        return
    g.client.dump(str(TOKENS))
    out(status="ok")


def cmd_mfa() -> None:
    code = str(json.loads(sys.stdin.read() or "{}").get("code") or "").strip()
    state = read_json(MFA_STATE)
    if not state:
        out(status="error", message="Login session expired. Sign in again.")
        return
    g = client(return_on_mfa=True)
    g.resume_login(state, code)
    private_dir(TOKENS)
    g.client.dump(str(TOKENS))
    MFA_STATE.unlink(missing_ok=True)
    out(status="ok")


SERVICES = ("https://connect.garmin.com/app", "https://mobile.integration.garmin.com/gcm/ios")


def cmd_ticket() -> None:
    """Вход билетом со страницы Garmin в окне приложения: пароль сюда не попадает вовсе."""
    data = json.loads(sys.stdin.read() or "{}")
    ticket, service = str(data.get("ticket") or ""), data.get("service")
    if not ticket.startswith("ST-") or service not in SERVICES:
        out(status="error", message="Garmin did not return a sign-in ticket.")
        return
    g = client()
    # Внутренний метод библиотеки: меняет билет на токен доступа и токен обновления.
    g.client._exchange_service_ticket(ticket, service_url=service)
    if not g.client.di_refresh_token:
        out(status="error", message="Garmin did not issue a token for this sign-in.")
        return
    private_dir(SUPPORT)
    private_dir(TOKENS)
    g.client.dump(str(TOKENS))
    out(status="ok")


def cmd_fetch() -> None:
    if not (TOKENS / "garmin_tokens.json").exists():
        out(status="auth")
        return
    g = client()
    g.login(str(TOKENS))
    today = date.today()
    start = today - timedelta(days=DAYS - 1)
    s, e = start.isoformat(), today.isoformat()
    private_dir(RAW)
    private_dir(CACHE / "training")
    raw: dict[str, Any] = {}
    errors: dict[str, str] = {}

    def grab(name: str, fn, *args: Any) -> Any:
        try:
            raw[name] = fn(*args)
        except Exception as exc:  # один раздел не должен ронять остальные
            if type(exc).__name__ in ("GarminConnectAuthenticationError", "GarminConnectTooManyRequestsError"):
                raise
            errors[name] = f"{type(exc).__name__}: {exc}"[:300]
            raw[name] = None
        return raw[name]

    grab("profile", g.get_user_profile)
    if not norm_profile(raw.get("profile"), today):
        grab("profile", g.get_personal_information)
    grab("hrv", g.get_hrv_data_range, s, e)
    grab("training_today", g.get_training_status, e)
    if not norm_focus(raw.get("training_today")):
        grab("load_balance", g.get_training_four_week_load_balance, e)
    grab("readiness", g.get_training_readiness_range, s, e)
    grab("sleep", g.get_sleep_scores_daily, s, e)
    # Дневная статистика отдается не больше чем за 28 дней за запрос: берем кусками и склеиваем.
    def pieces(fn):
        def run() -> list:
            rows, first = [], start
            while first <= today:
                last = min(first + timedelta(days=27), today)
                rows.extend(fn(first.isoformat(), last.isoformat()) or [])
                first = last + timedelta(days=1)
            return rows
        return run

    grab("body_battery", pieces(g.get_daily_body_battery_stats))
    grab("heart_rate", pieces(g.get_daily_heart_rate_stats))
    grab("stress", pieces(g.get_daily_stress_stats))
    if not norm_status(raw.get("training_today")).get("vo2max"):
        grab("vo2max", g.get_max_metrics_latest, e)

    # Нагрузка по дням: за прошлые дни ответ не меняется, держим в кэше.
    def training_day(day: date) -> tuple[str, Any]:
        key = day.isoformat()
        cached = CACHE / "training" / f"{key}.json"
        settled = day <= today - timedelta(days=2)
        if settled and cached.exists():
            return key, read_json(cached)
        try:
            payload = g.get_daily_training_status(key)
            if not norm_load_day(payload, key):
                payload = g.get_training_status(key)
        except Exception as exc:
            if type(exc).__name__ in ("GarminConnectAuthenticationError", "GarminConnectTooManyRequestsError"):
                raise
            errors.setdefault("training_days", f"{type(exc).__name__}: {exc}"[:300])
            return key, None
        if settled and payload:
            write_json(cached, payload)
        return key, payload

    past = [start + timedelta(days=i) for i in range(DAYS - 1)]
    with ThreadPoolExecutor(max_workers=4) as pool:
        raw["training_days"] = dict(pool.map(training_day, past))
    raw["training_days"][e] = raw.get("training_today")

    for name, payload in raw.items():
        if name != "profile":  # в профиле личные данные, на диск идет только возраст и пол
            write_json(RAW / f"{name}.json", payload)
    g.client.dump(str(TOKENS))  # токен мог обновиться
    data = build(raw, today, errors=errors)
    write_json(DATA, data, mode=0o644)
    out(status="ok", errors=errors)


def cmd_demo() -> None:
    """Пример в тех же формах, что отдает Garmin: проверяет и разбор, и графики."""
    rnd = random.Random(7)
    today = date.today()
    days = [today - timedelta(days=DAYS - 1 - i) for i in range(DAYS)]
    hrv, training, readiness, sleep, bb, hr, stress = [], {}, [], [], [], [], []
    weekly, acute, chronic = 47.0, 520.0, 560.0
    for i, d in enumerate(days):
        key = d.isoformat()
        dip = 10 * math.exp(-((i - 19) ** 2) / 14)
        night = 47 + 5 * math.sin(i / 4.5) - dip * 1.6 + rnd.uniform(-5, 5)
        weekly += (night - weekly) / 5
        low_upper, bal_low, bal_up = 37 + i * 0.03, 42 + i * 0.03, 53 + i * 0.03
        status = "LOW" if weekly < low_upper else "UNBALANCED" if weekly < bal_low or weekly > bal_up else "BALANCED"
        hrv.append({"calendarDate": key, "weeklyAvg": round(weekly), "lastNightAvg": round(night),
                    "lastNight5MinHigh": round(night + 22), "status": status,
                    "feedbackPhrase": f"HRV_{status}_2",
                    "baseline": {"lowUpper": round(low_upper), "balancedLow": round(bal_low),
                                 "balancedUpper": round(bal_up), "markerValue": 0.4}})
        session = rnd.choice([0, 0, 90, 140, 210, 60, 320]) * (1.5 if 14 <= i <= 19 else 1)
        acute += session - acute / 7
        chronic += (acute - chronic) / 28
        ratio = acute / chronic
        training[key] = {"mostRecentTrainingStatus": {"latestTrainingStatusData": {"3400000001": {
            "calendarDate": key, "trainingStatus": 7, "trainingStatusFeedbackPhrase": "PRODUCTIVE_6",
            "primaryTrainingDevice": True,
            "acuteTrainingLoadDTO": {
                "acwrPercent": 47, "acwrStatus": "HIGH" if ratio > 1.5 else "LOW" if ratio < 0.8 else "OPTIMAL",
                "dailyTrainingLoadAcute": round(acute), "dailyTrainingLoadChronic": round(chronic),
                "minTrainingLoadChronic": round(chronic * 0.8, 1), "maxTrainingLoadChronic": round(chronic * 1.5, 1),
                "dailyAcuteChronicWorkloadRatio": round(ratio, 1)}}}}}
        score = max(5, min(99, round(62 + 18 * math.sin(i / 3) - dip * 3 + rnd.uniform(-8, 8))))
        readiness.append({"calendarDate": key, "timestamp": f"{key}T06:40:00.0", "score": score,
                          "level": "PRIME" if score >= 95 else "HIGH" if score >= 75 else "MODERATE" if score >= 50 else "LOW" if score >= 25 else "POOR",
                          "inputContext": "AFTER_WAKEUP_RESET"})
        sleep.append({"calendarDate": key, "value": max(35, min(98, round(78 + rnd.uniform(-16, 12) - dip)))})
        bb.append({"calendarDate": key, "values": {"highBodyBattery": round(82 + rnd.uniform(-22, 16) - dip),
                                                   "lowBodyBattery": round(18 + rnd.uniform(-10, 14))}})
        hr.append({"calendarDate": key, "values": {"restingHR": round(47 + dip / 3 + rnd.uniform(-1.5, 2)),
                                                   "wellnessMaxAvgHR": 142, "wellnessMinAvgHR": 44}})
        stress.append({"calendarDate": key, "values": {"overallStressLevel": round(27 + dip + rnd.uniform(-6, 9))}})
    last = today.isoformat()
    training[last]["mostRecentTrainingLoadBalance"] = {"metricsTrainingLoadBalanceDTOMap": {"3400000001": {
        "calendarDate": last, "primaryTrainingDevice": True,
        "monthlyLoadAerobicLow": 742.3, "monthlyLoadAerobicHigh": 1104.8, "monthlyLoadAnaerobic": 96.4,
        "monthlyLoadAerobicLowTargetMin": 480, "monthlyLoadAerobicLowTargetMax": 1010,
        "monthlyLoadAerobicHighTargetMin": 620, "monthlyLoadAerobicHighTargetMax": 1150,
        "monthlyLoadAnaerobicTargetMin": 150, "monthlyLoadAnaerobicTargetMax": 480,
        "trainingBalanceFeedbackPhrase": "ANAEROBIC_SHORTAGE"}}}
    training[last]["mostRecentVO2Max"] = {"generic": {"calendarDate": last, "vo2MaxPreciseValue": 53.4, "vo2MaxValue": 53}}
    born = date(today.year - 36, 3, 14).isoformat()
    raw = {"profile": {"userData": {"gender": "MALE", "birthDate": born}},
           "hrv": {"hrvSummaries": hrv}, "training_days": training, "training_today": training[last],
           "readiness": readiness, "sleep": sleep, "body_battery": bb, "heart_rate": hr, "stress": stress}
    private_dir(SUPPORT)
    target = Path(sys.argv[2]) if len(sys.argv) > 2 else DATA
    write_json(target, build(raw, today, demo=True), mode=0o644)
    out(status="ok", path=str(target))


def cmd_status() -> None:
    out(status="ok", signedIn=(TOKENS / "garmin_tokens.json").exists())


def cmd_logout() -> None:
    (TOKENS / "garmin_tokens.json").unlink(missing_ok=True)
    MFA_STATE.unlink(missing_ok=True)
    out(status="ok")


def main() -> int:
    command = sys.argv[1] if len(sys.argv) > 1 else ""
    handler = {"login": cmd_login, "mfa": cmd_mfa, "ticket": cmd_ticket, "fetch": cmd_fetch, "demo": cmd_demo,
               "status": cmd_status, "logout": cmd_logout}.get(command)
    if not handler:
        out(status="error", message=f"unknown command: {command}")
        return 2
    try:
        handler()
        return 0
    except Exception as exc:
        kind = type(exc).__name__
        status = {"GarminConnectAuthenticationError": "auth",
                  "GarminConnectTooManyRequestsError": "rate"}.get(kind, "error")
        # У входа «auth» значит неверные данные, у fetch — что вход протух.
        out(status=status, message=str(exc).split("\n")[0][:300], kind=kind)
        return 1


if __name__ == "__main__":
    sys.exit(main())
