#!/usr/bin/env python3
"""Local Phase 5 security and lifecycle checks. Does not print tokens or secrets."""

from __future__ import annotations

import json
import re
import subprocess
import time
import urllib.error
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PSQL = ["psql", "postgresql://postgres:postgres@127.0.0.1:54322/postgres", "-v", "ON_ERROR_STOP=1", "-At"]


def load_env() -> dict[str, str]:
    env: dict[str, str] = {}
    for line in (ROOT / ".env").read_text().splitlines():
        if "=" in line and not line.startswith("#"):
            key, value = line.split("=", 1)
            env[key] = value
    return env


def q(sql: str) -> str:
    return subprocess.check_output(PSQL + ["-c", sql], text=True).strip()


def as_user(uid: str, sql: str, check: bool = True):
    wrapped = f"""
    begin;
    select set_config('request.jwt.claim.sub', '{uid}', true);
    select set_config('request.jwt.claim.role', 'authenticated', true);
    select set_config('request.jwt.claims', '{{"sub":"{uid}","role":"authenticated"}}', true);
    set local role authenticated;
    {sql}
    rollback;
    """
    result = subprocess.run(PSQL + ["-c", wrapped], text=True, capture_output=True)
    if check and result.returncode != 0:
        raise RuntimeError((result.stderr or result.stdout)[-500:])
    return result


def request(method: str, url: str, anon: str, token: str | None = None, body=None):
    data = None if body is None else json.dumps(body).encode()
    headers = {
        "apikey": anon,
        "Authorization": f"Bearer {token or anon}",
        "Content-Type": "application/json",
    }
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req) as resp:
            raw = resp.read().decode()
            return resp.status, json.loads(raw) if raw else None
    except urllib.error.HTTPError as err:
        raw = err.read().decode()
        try:
            parsed = json.loads(raw) if raw else None
        except Exception:
            parsed = raw
        return err.code, parsed


def login(email: str, base: str, anon: str) -> str:
    status, body = request("POST", f"{base}/auth/v1/otp", anon, body={"email": email, "create_user": False})
    if status >= 400:
        raise RuntimeError(f"otp request failed for {email}: {status}")
    otp = None
    for _ in range(25):
        time.sleep(0.3)
        with urllib.request.urlopen("http://127.0.0.1:54324/api/v1/messages") as resp:
            messages = json.loads(resp.read().decode()).get("messages") or []
        for msg in messages:
            mid = msg.get("ID") or msg.get("id")
            with urllib.request.urlopen(f"http://127.0.0.1:54324/api/v1/message/{mid}") as resp:
                detail = json.loads(resp.read().decode())
            recipients = "".join(
                (item.get("Address") or "") for item in (detail.get("To") or []) if isinstance(item, dict)
            )
            if email not in recipients:
                continue
            text = (detail.get("Text") or "") + (detail.get("HTML") or "")
            match = re.search(r"\b(\d{6})\b", text)
            if match:
                otp = match.group(1)
                break
        if otp:
            break
    if not otp:
        raise RuntimeError(f"OTP not found for {email}")
    status, body = request(
        "POST",
        f"{base}/auth/v1/verify",
        anon,
        body={"email": email, "token": otp, "type": "email"},
    )
    if status >= 400 or not isinstance(body, dict) or not body.get("access_token"):
        raise RuntimeError(f"verify failed for {email}: {status}")
    return body["access_token"]


def expect(failures: list[str], label: str, condition: bool, detail: str = "") -> None:
    print(("PASS" if condition else "FAIL"), label, detail)
    if not condition:
        failures.append(label)


def main() -> None:
    env = load_env()
    base = env["SUPABASE_URL"]
    anon = env["SUPABASE_ANON_KEY"]
    failures: list[str] = []

    diner = q("select id from public.users where email = 'diner.e2e@example.com'")
    runner = q("select id from public.users where email = 'runner.e2e@example.com'")
    admin = q("select id from public.users where email = 'ops.e2e@example.com'")
    restaurant = q("select id from public.restaurants where is_sample = true order by name limit 1")

    expect(
        failures,
        "samples_unconsented",
        q("select count(*) from public.restaurants where is_sample and consent_signed_at is not null") == "0",
    )
    expect(
        failures,
        "handoff_hidden",
        q(
            "select count(*) from information_schema.columns where table_schema='public' and table_name='jobs_client' and column_name='handoff_token'"
        )
        == "0",
    )
    expect(
        failures,
        "anon_cannot_execute_create_booking",
        q("select has_function_privilege('anon', 'public.create_booking(uuid, integer, jsonb, timestamptz, timestamptz, text)', 'execute')::text")
        == "false",
    )
    expect(
        failures,
        "anon_cannot_execute_handoff_token",
        q("select has_function_privilege('anon', 'public.get_runner_handoff_token(uuid)', 'execute')::text") == "false",
    )
    expect(
        failures,
        "anon_cannot_execute_admin_rpc",
        q("select has_function_privilege('anon', 'public.admin_update_restaurant(uuid, boolean, boolean, boolean, boolean, boolean, boolean, text, text, boolean)', 'execute')::text")
        == "false",
    )

    diner_confirm = as_user(
        diner,
        f"select public.confirm_restaurant_booking('{restaurant}'::uuid, 'confirmed', 'no');",
        check=False,
    )
    expect(failures, "diner_cannot_confirm", diner_confirm.returncode != 0)

    runner_admin = as_user(
        runner,
        f"select public.admin_set_runner_verification('{runner}'::uuid, true);",
        check=False,
    )
    expect(failures, "runner_cannot_verify", runner_admin.returncode != 0)

    jobs_table = as_user(diner, "select count(*) from public.jobs;", check=False)
    expect(failures, "diner_jobs_table_hidden", jobs_table.returncode != 0)

    admin_jobs = as_user(admin, "select count(*) from public.jobs_client;")
    expect(failures, "admin_jobs_client", admin_jobs.returncode == 0)

    diner_token = login("diner.e2e@example.com", base, anon)
    runner_token = login("runner.e2e@example.com", base, anon)
    admin_token = login("ops.e2e@example.com", base, anon)

    status, body = request("GET", f"{base}/rest/v1/jobs?select=id,handoff_token", anon, diner_token)
    expect(failures, "api_jobs_hidden", status in (401, 403), str(status))

    status, body = request(
        "POST",
        f"{base}/rest/v1/rpc/create_booking",
        anon,
        body={
            "p_restaurant_id": restaurant,
            "p_party_size": 2,
            "p_preorder_items": [],
            "p_slot_start": "2026-12-16T00:00:00Z",
            "p_slot_end": "2026-12-16T01:00:00Z",
            "p_service_type": "queue_relay",
        },
    )
    expect(failures, "anon_create_booking_blocked", status >= 400, str(status))

    status, body = request(
        "POST",
        f"{base}/rest/v1/rpc/admin_update_restaurant",
        anon,
        diner_token,
        {"p_restaurant_id": restaurant, "p_accepting_requests": False},
    )
    expect(failures, "diner_admin_rpc_blocked", status >= 400, str(status))

    status, body = request("GET", f"{base}/rest/v1/jobs_client?select=id,status", anon, runner_token)
    expect(failures, "runner_jobs_client", status == 200 and isinstance(body, list), str(status))

    status, body = request("GET", f"{base}/rest/v1/runner_profiles?select=user_id", anon, admin_token)
    expect(failures, "admin_runner_list", status == 200 and isinstance(body, list) and len(body) >= 1, str(status))

    status, body = request(
        "POST",
        f"{base}/functions/v1/create-payment",
        anon,
        diner_token,
        {"bookingId": "00000000-0000-0000-0000-000000000000"},
    )
    expect(failures, "create_payment_unknown_booking", status >= 400, str(status))

    status, body = request("POST", f"{base}/functions/v1/stripe-webhook", anon, body={"type": "ping"})
    expect(failures, "webhook_unsigned_rejected", status >= 400, str(status))

    print("FAILS", failures)
    if failures:
        raise SystemExit(1)


if __name__ == "__main__":
    main()
