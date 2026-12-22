#!/usr/bin/env python3
"""Writes the fake push payloads for the Lock Screen App Store screenshot.

Every text is the final text a device shows for that alert: the push
service's format strings as worded by the app and its notification service extension (AppStoreAlertContent,
AppStoreRevenueAlertContent), with the pt-BR values of Localizable.xcstrings.
Only fake-data names (docs/FAKE_DATA.md): Northwind Labs, Trailhead,
Ledger Pocket, Mosaic Notes, northwind-dana. Pushed oldest first, so the
last entry ends up on top of the Lock Screen.

Usage: python3 make_payloads.py   → en/NN.apns and pt/NN.apns next to this file
"""
import json, os

HERE = os.path.dirname(os.path.abspath(__file__))
BUNDLE = "zeroSixteen.stackconnect"

# (category, thread, title, subtitle, body) per language
ALERTS = [
    # App Store Connect: buildUploadStateUpdated → COMPLETE
    dict(category="ASC_ALERT", thread="asc-hook-mosaic",
         en=("Mosaic Notes", None, "A build finished processing"),
         pt=("Mosaic Notes", None, "Uma build terminou de ser processada")),
    # Azure DevOps: PR build failed (pr_check_failed)
    dict(category="CODE_HOST_ALERT", thread="azure-amperia-ios",
         en=("Check failed on #214", "northwind/Mobile/amperia-ios", "PR Build failed on feature/offline-sync"),
         pt=("Verificação falhou em #214", "northwind/Mobile/amperia-ios", "PR Build falhou em feature/offline-sync")),
    # GitLab: deployment success
    dict(category="CODE_HOST_ALERT", thread="gitlab-trailhead-api",
         en=("Deployed to production", "northwind/mobile/trailhead-api", "v4.3.0 by northwind-dana"),
         pt=("Implantado em production", "northwind/mobile/trailhead-api", "v4.3.0 por northwind-dana")),
    # App Store Server Notifications: SUBSCRIBED (revenue)
    dict(category="ASC_REVENUE", thread="revenue|asc-hook-trailhead",
         en=("Trailhead", None, "New subscription: trailhead.pro.yearly · $9.99"),
         pt=("Trailhead", None, "Nova assinatura: trailhead.pro.yearly · R$ 49,90")),
    # GitHub Actions: workflow failed on the default branch (ci_failed_default)
    dict(category="CODE_HOST_ALERT", thread="github-trailhead-ios",
         en=("CI failed on main", "northwind-labs/trailhead-ios", "Tests #812 failed"),
         pt=("CI falhou em main", "northwind-labs/trailhead-ios", "Tests #812 falhou")),
    # App Store Connect: appStoreVersionAppVersionStateUpdated → PENDING_DEVELOPER_RELEASE
    dict(category="ASC_ALERT", thread="asc-hook-ledger",
         en=("Ledger Pocket", None, "Version 2.7.0 is now Pending Developer Release"),
         pt=("Ledger Pocket", None, "A versão 2.7.0 agora está em: Aguardando lançamento pelo desenvolvedor")),
]

for lang in ("en", "pt"):
    out = os.path.join(HERE, lang)
    os.makedirs(out, exist_ok=True)
    for i, a in enumerate(ALERTS, 1):
        title, subtitle, body = a[lang]
        alert = {"title": title, "body": body}
        if subtitle:
            alert["subtitle"] = subtitle
        payload = {
            "Simulator Target Bundle": BUNDLE,
            "aps": {"alert": alert, "sound": "default", "thread-id": a["thread"], "category": a["category"]},
            "sc": {"v": 1, "fake": True},
        }
        with open(os.path.join(out, f"{i:02d}.apns"), "w") as f:
            json.dump(payload, f, ensure_ascii=False, indent=2)
print("ok")
