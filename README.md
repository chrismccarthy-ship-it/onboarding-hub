# 🏦 Onboarding Hub

### A white-label client & employee onboarding platform for Salesforce
**Service Cloud · Experience Cloud · Agentforce-ready**

> One configurable dashboard that rebrands per bank (Citi, Citizens, ICE…) by changing a single field. Covers B2B/B2C onboarding, KYC, integration setup, and enablement — with an internal ops view, a client-facing Experience Cloud portal, and Agentforce service-agent access.

---

![Onboarding Hub — internal view, Citi branding](docs/preview/01-internal-citi.png)

---

## The three phases

| Phase | What it adds |
|---|---|
| **Phase 1 — Platform** | The data model (`Checklist__c` → `Checklist_Item__c` → `Checklist_Item_Step__c` + `Dashboard_Config__c`), the `onboardingHub` dashboard LWC, the cacheable controller with server-side portal filtering, Agentforce actions, and instant per-bank rebranding. |
| **Phase 2 — AI document intelligence** | A client uploads a document, an AI reads it (Agentforce Models API), the KYC business fields populate on the record, the item auto-completes above a confidence threshold, and low-confidence extractions route to a human. Adds the `onboardingDocUpload` + `onboardingPortal` LWCs and a Prompt Builder template. |
| **Phase 3 — Engine** | A scheduled reminder/escalation engine, multi-channel notifications (Email + in-app bell real; Slack + SMS config-gated), and PDF document generation + email-back. Adds `Notification_Log__c` and an escalation ladder. |

## Previews

| Internal · Citi | Internal · Citizens (one-field rebrand) |
|---|---|
| ![Internal Citi](docs/preview/01-internal-citi.png) | ![Internal Citizens](docs/preview/02-internal-citizens.png) |

| External portal | Portal on mobile |
|---|---|
| ![Portal](docs/preview/03-portal-external.png) | ![Mobile](docs/preview/04-portal-mobile.png) |

Full walkthrough — architecture, configuration, usage, and limitations: **[`OnboardingHub_SOLUTION_GUIDE.md`](OnboardingHub_SOLUTION_GUIDE.md)**.

## Repository layout

```
onboarding-hub/
├── README.md
├── OnboardingHub_SOLUTION_GUIDE.md     all-phases solution guide
├── PHASE1_GUIDE.md                     Phase 1 detail
├── OnboardingHub_Phase1_DemoData.apex  Phase 1 demo data
├── docs/preview/                       rendered screenshots + HTML mockups
├── force-app/  +  sfdx-project.json    Phase 1 SFDX project (root)
├── phase2/                             Phase 2 SFDX project  (AI doc intelligence) — NOT YET IN THIS REPO
└── phase3/                             Phase 3 SFDX project  (reminders, notifications, doc-gen)
```

Each phase is its own source-format SFDX project, deployed in order against the same org.

> **Phase 2 source is not in this repository yet.** It is deployed in the dev org and still has to be pushed from the machine that holds it. Until then, Phase 3 deploys only into an org that already has Phase 2.

## Quick start

```bash
# Phase 1 (root)
sf project deploy start --source-dir force-app --target-org <alias> --ignore-conflicts
sf org assign permset --name OnboardingHub_Admin --target-org <alias>
sf apex run --file ./OnboardingHub_Phase1_DemoData.apex --target-org <alias>

# Phase 2 (once its source is in the repo)
sf project deploy start --source-dir phase2/force-app --target-org <alias> --ignore-conflicts

# Phase 3
sf project deploy start --source-dir phase3/force-app --target-org <alias> --ignore-conflicts
sf org assign permset --name OnboardingHub_Phase3 --target-org <alias>
```

Then drop the **Onboarding Hub** component on a Lightning page, set **Internal View** and **Branding Config Name** (`Citi` / `Citizens`), and point it at a checklist.

## Prerequisites

- Einstein Generative AI **ON**; the running user has **Einstein Generative AI User** (Phase 2).
- Assign the `OnboardingHub_Admin` and `OnboardingHub_Phase3` permission sets to **internal users only**. `OnboardingHub_Admin` carries field access and the `Onboarding_Internal_User` custom permission, which is what unlocks the internal view. Never give it to portal users.
- Assign the `Checklist__c` **Client** / **Employee** record types on the relevant profiles.

## Security model

The server decides who is internal. `getDashboard` returns the internal view only to a user who asks for it **and** holds the `Onboarding_Internal_User` custom permission. Everyone else gets the external view, whose queries never select internal notes, the Tax ID, reminder tracking, or items with `Visible_In_Portal__c = false`. Users without the permission can complete portal-visible items only. Client-to-client isolation still depends on your org's sharing settings for `Checklist__c` (set it to Private and share by Account or Contact).

---

*API version 62.0 · source-format SFDX · no managed package.*
