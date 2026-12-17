<h1 align="center">Commerce Apps</h1>
<h3 align="center">Salesforce Commerce Cloud</h3>

<p align="center">
  Build, package, and distribute installable extensions for Salesforce Commerce Cloud storefronts.
</p>

<p align="center">
  <a href="#quick-start">Quick Start</a> •
  <a href="#published-apps">Published Apps</a> •
  <a href="#contributing">Contributing</a> •
  <a href="#disclaimer">Disclaimer</a>
</p>

---

## What Are Commerce Apps?

Commerce Apps are packaged extensions that add capabilities to [Storefront Next](https://developer.salesforce.com/docs/commerce/b2c-commerce) storefronts. A single app can bundle frontend UI components, backend API adapters, platform configuration, and merchant setup guidance into one installable unit called a **Commerce App Package (CAP)**.

Merchants install Commerce Apps through Business Manager with a click-to-install experience. Developers build them here.

**Three ways to build:**

| Path | You Build | Platform Provides | Example |
|------|-----------|-------------------|---------|
| **UI Target Only** | React components for storefront extension points | Build-time injection via Vite plugin | Ratings widget, store locator, loyalty badge |
| **API Adapter Only** | Script API hooks implementing platform contracts | Hook dispatch, lifecycle management | Tax calculation (Avalara), fraud detection |
| **Full App** | Both UI components and backend adapters | All of the above | Shipping estimator, BNPL provider |

Apps that target a storefront must declare Storefront Next (SFNext) support; SFRA support is additive and may only be declared alongside SFNext — SFRA-only apps aren't accepted.

## Quick Start

### Using Agent Skills

If you're using Claude Code, Cursor, Copilot, or another IDE with plugin support, install the `cap-dev` plugin for skills that streamline the full development workflow — see [Agent Skills](#agent-skills) below.

### Manual Development

Build your app directory with the following CAP structure:

```
commerce-{app-name}-app-v{version}/
├── commerce-app.json                # App metadata
├── README.md                        # Documentation
├── app-configuration/
│   ├── tasksList.json              # Post-install merchant setup steps
│   └── adminComponents.json        # Optional: BM admin UI components (e.g., storefrontComponentVisibility)
├── icons/                          # App icon (required)
│   └── {icon-filename}.png         # CI extracts to commerce-apps-manifest/icons/
├── cartridges/                     # Backend-only or Fullstack apps
│   ├── site_cartridges/{name}/    # Script API hook implementations
│   │   ├── package.json
│   │   ├── cartridge/scripts/
│   │   │   ├── hooks.json         # Registers hooks with the platform
│   │   │   ├── hooks/             # Hook implementations
│   │   │   ├── helpers/           # Business logic
│   │   │   └── services/          # Service framework wrappers
│   │   └── test/                  # Unit tests
│   └── bm_cartridges/             # Business Manager extensions (optional)
├── storefront-next/src/extensions/{name}/  # UI-only or Fullstack apps
│   ├── target-config.json         # Maps components → storefront extension points
│   ├── index.ts                   # Barrel exports
│   ├── components/
│   └── locales/                   # Required: en-US, en-GB, it-IT
│       ├── en-US/translations.json
│       ├── en-GB/translations.json
│       └── it-IT/translations.json
├── impex/                          # Backend-only or Fullstack apps
│   ├── install/                   # Service configs, custom attributes, preferences
│   │   ├── services.xml
│   │   ├── meta/
│   │   │   ├── system-objecttype-extensions.xml
│   │   │   └── custom-objecttype-definitions.xml
│   │   └── sites/SITEID/
│   │       └── preferences.xml
│   └── uninstall/                 # Cleanup for uninstalled apps
│       └── services.xml
```

**Three architectures:**
- **UI-only**: Has `storefront-next/`, no `cartridges/` or `impex/`
- **Backend-only**: Has `cartridges/` and `impex/`, no `storefront-next/`
- **Fullstack**: Has all three: `storefront-next/`, `cartridges/`, and `impex/`

### `app-configuration/adminComponents.json` (optional)

Declares Business Manager admin UI components that the merchant sees after installing the app. The file is a JSON object with a `configuration` array of interactive setting entries. Every entry must be an object with a non-empty string `type`. Other fields like `header` and `description` are free-form and not validated.

The currently supported component type is **`storefrontComponentVisibility`**, which renders one boolean toggle per UI target the app registers, letting the merchant turn each target on or off without touching code. Toggling a target opens a PR against the merchant's Storefront Next repo to update `target-config.json`. When `type` is `storefrontComponentVisibility`, `attributes[]` is required:

| Field | Type | Required | Description |
|---|---|---|---|
| `id` | string | Yes | The `sfcc.*` UI target ID this toggle controls. Must match a target the app registers in `storefront-next/src/extensions/{appName}/target-config.json`. |
| `label` | string | Yes | Label shown next to the toggle in BM. |
| `defaultValue` | boolean | Yes | Whether the surface area is enabled by default on install. |

Example:

```json
{
  "configuration": [
    {
      "type": "storefrontComponentVisibility",
      "header": "Component Visibility",
      "description": "Control where the component appears on the storefront.",
      "attributes": [
        { "id": "sfcc.checkout.shippingAddress.after", "label": "Show on Checkout", "defaultValue": true },
        { "id": "sfcc.orderSummary.adjustments",       "label": "Show on Order Summary", "defaultValue": false }
      ]
    }
  ]
}
```

CI validates this file's shape on PR. If the file is omitted, the merchant doesn't see a visibility section in BM and every registered target stays enabled.

### Backend Extension Points by Domain

Backend apps register hooks as `sfcc.app.<domain>.<name>` in `hooks.json`. The exported function name must equal the last segment of the hook name. CI (`.github/scripts/validate-hooks.sh`, configured by `.github/config/domain-hooks.json`) checks these on every ZIP:

| Domain | Required hooks | Optional hooks |
|--------|----------------|----------------|
| `tax` | `calculate`, `commit`, `cancel` | |
| `shipping` | `calculate`, `quote` | `estimate` |
| `payment` | `getClaimedPaymentMethods`, `onAttemptOrderTransition`, `reversePayment` | `afterCreateBasketPaymentInstrument`, `afterUpdateBasketPaymentInstrument`, `afterCreateOrderPaymentInstrument`, `afterUpdateOrderPaymentInstrument`, `authorizePayment`, `cancelAuthorization`, `capturePayment`, `refundCapture` |
| `giftcard` | `getBalance`, `capture`, `refund` | |
| `fraud` | at least one of `beforePayment`, `afterPayment` | |
| `oms` | `order.retrieve`, `order.list`, `order.cancel`, `order.return` | `order.accessControl`, `order.reasonCodes` |

`checkConnectionHealth` is optional for every domain. Other domains have no required backend hooks.

Why these are required: a gift card app without `capture` places orders without charging the card; without `refund` a failed payment leaves the card unrefunded. A payment app without `reversePayment` throws when the platform needs to reverse a payment. Shipping `quote` and `calculate` must agree so the price shown at shipping-method selection matches the basket total. Gift card `capture`/`refund` must be idempotent. `afterPayment` (fraud) must not call `OrderMgr`. `payment` apps must not claim the reserved `COMMERCE_APP_GIFT_CARD` payment method.

Enforcement: violations for `tax`, `shipping`, `payment`, `giftcard`, `fraud` and `oms` fail the build (the `enforce` value per domain in `domain-hooks.json`). Hooks are located the way the platform does it: a site cartridge `package.json` must have a `"hooks"` entry pointing to your `hooks.json`. Salesforce-native apps that ship no site cartridges (for example `sf-payments`) are exempt.

CI warns, and does not fail the build, when a registered hook does not start with `sfcc.app.*`. The same warnings are listed at the top of the verify-zip job summary. Use the domain extension points in the table above (`sfcc.app.<domain>.*`). On `tax`, which has a strict allow-list, a non-`sfcc.app.tax.*` hook is also an error.

### Connection Health Check Hook (optional)

Any Commerce App can implement a **connection health check hook** so Business Manager displays connectivity status on the app's tile in the Checkout Hub. The hook is called when a merchant loads the app details page or manually refreshes the connection status — it shows a health badge (Healthy, Degraded, Unhealthy, or Unknown) alongside an optional message and remediation hint. How you define "connection" is up to you — it could be an API endpoint, a credential validation, a third-party service ping, or any check that confirms your app's external dependency is reachable.

#### Hook Registration

Add the hook entry to your cartridge's `hooks.json`:

```json
{
  "hooks": [
    {
      "name": "sfcc.app.<domain>.checkConnectionHealth",
      "script": "./hooks/checkConnectionHealth.js"
    }
  ]
}
```

Replace `<domain>` with your app's domain (e.g., `tax`, `shipping`, `payment`). The hook name **must** follow the `sfcc.app.<domain>.checkConnectionHealth` convention — the platform uses it to associate the hook with your app's installation.

#### Hook Implementation

The hook must export a `checkConnectionHealth` function that returns a `dw.system.Status`:

```javascript
'use strict';

var Status = require('dw/system/Status');

exports.checkConnectionHealth = function () {
    var myService = require('*/cartridge/scripts/services/myService');

    try {
        var result = myService.call('GET', '/health', null);

        if (result.success) {
            var status = new Status(Status.OK, 'HEALTHY');
            status.addDetail('message', 'Service responded in ' + result.latency + 'ms');
            return status;
        }

        var unhealthy = new Status(Status.ERROR, 'UNHEALTHY');
        unhealthy.addDetail('message', 'Unable to reach service');
        unhealthy.addDetail('remediation',
            'Verify credentials in Administration > Operations > Services');
        return unhealthy;
    } catch (e) {
        var errorStatus = new Status(Status.ERROR, 'UNHEALTHY');
        errorStatus.addDetail('message', 'Unexpected error: ' + e.message);
        errorStatus.addDetail('remediation',
            'Verify credentials in Administration > Operations > Services');
        return errorStatus;
    }
};
```

#### Status Codes

The BM endpoint interprets the returned `Status` as follows:

| Return value | Health badge | When to use |
|---|---|---|
| `new Status(Status.OK, 'HEALTHY')` | **Healthy** | Service is reachable and credentials are valid |
| `new Status(Status.ERROR, 'DEGRADED')` | **Degraded** | Service is reachable but partially impaired (e.g., auth failed, rate-limited) |
| `new Status(Status.ERROR, 'UNHEALTHY')` | **Unhealthy** | Service is unreachable or returning errors |
| `null` or exception thrown | **Unknown** | Hook timed out or threw — platform handles gracefully |

#### Status Details

Use `status.addDetail(key, value)` to attach structured information that BM surfaces in the health indicator UI:

| Detail Key | Purpose | Example |
|---|---|---|
| `"message"` | Brief description of the current state | `"Service responded in 142ms"` |
| `"remediation"` | Actionable steps the merchant can take to fix a degraded/unhealthy state | `"Verify your API credentials in Administration > Operations > Services > myvendor.api"` |

Both values are surfaced **verbatim** in Business Manager. Keep them concise and merchant-friendly.

#### Localizing Health Check Messages

The hook executes in the **BM session locale** context, so you can use `dw.web.Resource` to provide translated messages:

```javascript
var Resource = require('dw/web/Resource');
var Status = require('dw/system/Status');

exports.checkConnectionHealth = function () {
    // ...
    var degraded = new Status(Status.ERROR, 'DEGRADED');
    degraded.addDetail('message',
        Resource.msg('healthcheck.degraded.message', 'myapp', null));
    degraded.addDetail('remediation',
        Resource.msgf('healthcheck.degraded.remediation', 'myapp', null, serviceName));
    return degraded;
};
```

Place resource bundles under `cartridge/templates/resources/` in your cartridge (e.g., `myapp.properties` for English, `myapp_de.properties` for German). The `Resource.msg()` call resolves against the BM admin's current language.

If you do not need localization, hardcoded English strings are acceptable — they flow through to the UI as-is.

#### Best Practices

- **Keep it lightweight.** The platform applies a CPU timeout. Prefer a simple ping or auth-check endpoint over heavy operations.
- **Always return a Status.** Never return `undefined` — return `null` if you cannot determine health, and the platform shows "Unknown."
- **Wrap in try/catch.** An unhandled exception produces an "Unknown" badge with no message. Catching lets you return a meaningful remediation hint.
- **Be specific in remediation.** Include the exact BM navigation path where the merchant can fix the issue (e.g., `Administration > Operations > Services > my.service.id`).
- **Test degraded states.** Use invalid credentials or an unreachable endpoint in your sandbox to verify degraded/unhealthy responses render correctly.

#### Apps Without a Health Check

If an app does not register `sfcc.app.<domain>.checkConnectionHealth`, the Checkout Hub tile does not display a health badge. The health check is optional — apps that don't depend on an external connection typically skip it.

## Published Apps

Apps are organized by domain and app name:

```
{domain}/{appName}/
  ├── {appName}-v{version}.zip     # The installable CAP
  └── catalog.json                  # Version history (updated by CI)

commerce-apps-manifest/
  ├── manifest.json                 # Root manifest with all app entries
  ├── icons/
  │   └── {iconName}.png            # App icons
  └── translations/
      ├── en-US.json                # App translations (minimum)
      ├── de.json
      ├── fr.json
      └── ... (13 locale files)
```

**Example structure:**

```
tax/
├── avalara-tax/
│   ├── avalara-tax-v0.2.8.zip
│   └── catalog.json
└── vertex-tax/
    ├── vertex-tax-v1.0.0.zip
    └── catalog.json

payment/
├── stripe-payment/
│   ├── stripe-payment-v1.0.0.zip
│   └── catalog.json
└── adyen-payment/
    ├── adyen-payment-v1.0.0.zip
    └── catalog.json

commerce-apps-manifest/
├── manifest.json              # Contains all app entries
├── icons/
│   ├── avalara.png
│   ├── stripe.png
│   └── bazaarvoice.png
└── translations/
    ├── en-US.json            # All app translations
    ├── de.json
    └── ... (13 locale files)
```

**Note:** Extracted app directories (`commerce-{app-name}-app-v{version}/`) are for development only and should NOT be committed to the repository.

### Domains

Every app's `domain` field must be one of these. Domains use hyphen-case. Provider domains (`tax`, `payment`, `shipping`) show under "Providers" on the checkout hub; all other domains show under "Additional Setup".

| Domain | Section | Description | Example Apps |
|--------|---------|-------------|--------------|
| `tax` | Providers | Tax calculation and compliance | Avalara, Vertex |
| `payment` | Providers | Payment processing | Stripe, Adyen, PayPal |
| `shipping` | Providers | Shipping and fulfillment | ShipStation, EasyPost |
| `ratings-and-reviews` | Additional Setup | Product ratings and reviews | Bazaarvoice, Yotpo, PowerReviews |
| `search` | Additional Setup | Product search and discovery | Algolia, Elasticsearch |
| `address-verification` | Additional Setup | Address validation and standardization | Smarty, Google Address Validation |
| `analytics` | Additional Setup | Analytics and reporting | Google Analytics, Segment |
| `fraud` | Additional Setup | Fraud detection and prevention | Custom fraud integrations |
| `giftcard` | Additional Setup | Gift card balance and redemption | Custom gift card integrations |
| `oms` | Additional Setup | Order management | Custom OMS integrations |
| `content-management` | Additional Setup | Content management and delivery | Salesforce CMS, Contentful |
| `merchandising` | Additional Setup | Merchandising and promotion experiences | Salesforce Approaching Discounts |
| `product-catalog` | Additional Setup | Product catalog management | Custom product catalog integrations |
| `scheduling` | Additional Setup | Scheduling and appointments | Custom scheduling integrations |
| `consent-management` | Additional Setup | Customer consent and privacy preferences | Custom consent management integrations |
| `media` | Additional Setup | Media assets and delivery | Custom media integrations |

## Tech Stack

Commerce App frontend extensions target the Storefront Next stack:

| Layer | Technology |
|-------|-----------|
| Framework | React 19 |
| Language | TypeScript (strict) |
| Build | Vite |
| Styling | Tailwind CSS 4 (`@theme inline`, no config file) |
| Components | ShadCN UI (29 primitives on Radix UI) |
| Variants | CVA (class-variance-authority) |
| Routing | React Router 7 |
| i18n | react-i18next |
| Component docs | Storybook 10 |
| Unit testing | Vitest + React Testing Library |
| E2E testing | CodeceptJS + Playwright |

Backend adapters use the Commerce Cloud Script API (CommonJS, `require('dw/...')` modules).

## Agent Skills

Turn your coding agent into a Commerce Apps specialist. Skills give Claude Code, Cursor, GitHub Copilot, and Codex deep expertise in scaffolding, packaging, validating, and submitting Commerce App Packages.

Skills follow the open [Agent Skills](https://agentskills.io/home) standard and work with [Claude Code](https://claude.ai/code), Cursor, GitHub Copilot, VS Code, Codex, and others.

> [!TIP]
> For B2C Commerce development and operations skills, also install the **B2C Developer Tooling** plugins. See the [B2C DX documentation](https://salesforcecommercecloud.github.io/b2c-developer-tooling/) for installation instructions.

### Quick Start

Install via your IDE's plugin marketplace or manually copy skills into your IDE's skills directory.

#### Claude Code

```bash
claude plugin marketplace add SalesforceCommerceCloud/commerce-apps
claude plugin install cap-dev --scope project
```

Use `--scope user` instead to install globally across all projects.

#### GitHub Copilot (VS Code)

In VS Code, open the Command Palette (`Cmd/Ctrl+Shift+P`) and run:

```
Chat: Install Plugin from Source
```

Then enter: `SalesforceCommerceCloud/commerce-apps`

#### GitHub Copilot CLI

```bash
copilot plugin marketplace add SalesforceCommerceCloud/commerce-apps
copilot plugin install cap-dev@commerce-apps
```

#### Codex

```bash
codex plugin marketplace add SalesforceCommerceCloud/commerce-apps
```

Then in Codex, run `/plugins`, select the "Commerce Apps" marketplace, and install the `cap-dev` plugin.

#### B2C CLI

The [B2C CLI](https://salesforcecommercecloud.github.io/b2c-developer-tooling/) can install skills to any supported IDE:

```bash
# Interactive — choose skillset, IDE, and skills
npx @salesforce/b2c-cli setup skills

# Non-interactive — install to a specific IDE
npx @salesforce/b2c-cli setup skills cap-dev --ide cursor

# Install globally (user scope)
npx @salesforce/b2c-cli setup skills cap-dev --ide cursor --global
```

#### Manual Installation

For IDEs without marketplace support, copy the skills directory:

| IDE | Project Path | User Path |
|-----|--------------|-----------|
| Cursor | `.cursor/skills/` | `~/.cursor/skills/` |
| Windsurf | `.windsurf/skills/` | `~/.codeium/windsurf/skills/` |
| Codex | `.codex/skills/` | `~/.config/codex/skills/` |
| OpenCode | `.opencode/skills/` | `~/.config/opencode/skills/` |

Copy the skills from this repository's `.claude/skills/` directory into the appropriate path for your IDE.

### Available Skills

| Skill | Description |
|-------|-------------|
| `scaffold-app` | Generate complete app structure (UI-only, Backend-only, or Fullstack) |
| `package-app` | Package app into registry-ready ZIP (handles new apps and version bumps) |
| `generate-service-impex` | Generate service credentials, profiles, and definitions |
| `generate-site-preferences-impex` | Generate custom site preference configurations |
| `generate-custom-object-impex` | Generate custom object type definitions |
| `validate-impex` | Validate impex XML syntax, structure, and common errors |
| `validate-app` | Comprehensive pre-submission validation (structure, manifest, SHA256, impex) |
| `submit-app` | Guided PR submission with automated GitHub CLI integration |

### Usage

Once installed, skills are available as slash commands in your IDE:

```
/scaffold-app        → Start a new Commerce App
/package-app         → Package for submission
/validate-app        → Run full validation suite
/submit-app          → Submit PR to registry
```

Or ask your agent naturally:

```
"Create a new tax app called my-tax"
"Package the my-tax app for submission"
"Validate my app before I submit"
"Generate service impex for a REST API integration"
```


## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md) for complete submission requirements.

### Publishing Workflow

**Using Agent Skills (Recommended):**

1. **Scaffold new app:** `/scaffold-app`
2. **Build your app code** (cartridges, extensions, etc.)
3. **Generate impex:** `/generate-service-impex`, `/generate-site-preferences-impex`
4. **Package app:** `/package-app`
5. **Validate:** `/validate-app`
6. **Submit PR:** `/submit-app`

**Manual Process:**

1. Build your app directory with required structure
2. Package as a CAP ZIP file: `zip -r my-app-v1.0.0.zip commerce-my-app-app-v1.0.0/ -x "*.DS_Store" -x "__MACOSX/*" -x "*/.*"`
3. Generate SHA256 hash: `shasum -a 256 my-app-v1.0.0.zip`
4. Update root manifest at `commerce-apps-manifest/manifest.json` with app entry (id, name, description, iconName, companyName, domain, version, zip, sha256). To be considered for featured placement in the commerce apps workspace, also add `featuredTagline`, `featuredLearnMoreUrl`, and `featuredImageName` (commit the image to `commerce-apps-manifest/featured-images/`). Do **not** set `isFeatured` or `badge` — both are reserved for Salesforce curation.
5. Add translations to `commerce-apps-manifest/translations/en-US.json` (minimum requirement)
6. Create `catalog.json` with INIT placeholder (new apps only)
7. Place ZIP at `{domain}/{appName}/` where `{appName}` matches the "id" field (e.g., `tax/avalara-tax/` or `address-verification/loqate-address-verification/`)
9. Delete old ZIP versions: `rm -f {app-name}-v*.zip` (keep only the latest version)
10. Commit ONLY the ZIP, root manifest, icon, translations, and catalog.json (do NOT commit extracted directories)
11. Open a PR

**CI Validation:** Validates ZIP structure, manifest format, and SHA256 hash. On merge, creates a Git tag, extracts app icons to `commerce-apps-manifest/icons/`, and updates the catalog automatically.

**Updating an app:** Update the ZIP, root manifest entry, and icon/translations (if changed). Do NOT add new versions to `catalog.json` (CI handles it). You may add `"deprecated": true` to existing versions if needed.

### What to Commit

Only commit these files to the repository:

✅ **DO commit:**
- `{domain}/{appName}/{appName}-v{version}.zip` - The packaged app
- `commerce-apps-manifest/manifest.json` - Root manifest with app entry
- `commerce-apps-manifest/translations/en-US.json` - App translations (minimum)
- `{domain}/{appName}/catalog.json` - Version catalog (new apps only, with INIT values)

**Note:** App icons are automatically extracted from the ZIP by the CI workflow and added to `commerce-apps-manifest/icons/` - do NOT manually commit icons.

❌ **DO NOT commit:**
- `commerce-{app-name}-app-v{version}/` - Extracted app directories (dev only)
- `.DS_Store`, `Thumbs.db` - System files
- `node_modules/` - Dependencies
- Old ZIP versions - Delete before committing
- IDE files (`.vscode/`, `.idea/`)

The repository `.gitignore` is configured to exclude extracted directories and system files.

### External Contributors

All external contributors must sign the Contributor License Agreement (CLA). A prompt to sign the agreement appears when a pull request is submitted.

Beyond the CLA, every published app must be covered by an appropriate ISV partnership agreement with Salesforce. This is a business/legal requirement independent of code review — contact your partner account manager if you're unsure whether your agreement covers the app you're submitting.

## Disclaimer

This repository may contain forward-looking statements that involve risks, uncertainties, and assumptions. If any such risks or uncertainties materialize or if any of the assumptions prove incorrect, results could differ materially from those expressed or implied. For more information, see [Salesforce SEC filings](https://investor.salesforce.com/financials/).

---

<p align="center">
  &copy; Copyright 2026 Salesforce, Inc. All rights reserved. Various trademarks held by their respective owners.<br>
  Built for ISV developers by the Commerce Apps team at Salesforce Commerce Cloud.
</p>
