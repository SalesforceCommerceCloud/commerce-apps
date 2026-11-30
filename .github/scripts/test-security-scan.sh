#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCAN="$SCRIPT_DIR/security-scan.sh"

PASS=0
FAIL=0
BUGS=0
TMPDIR_ROOT=""
cleanup() { [[ -n "$TMPDIR_ROOT" ]] && rm -rf "$TMPDIR_ROOT"; }
trap cleanup EXIT
TMPDIR_ROOT="$(mktemp -d)"

mkcap() {
  local d
  d="$(mktemp -d "$TMPDIR_ROOT/cap_XXXXXX")"
  printf '%s' "$d"
}

run_scan() {
  local rc=0
  LAST_OUTPUT="$(bash "$SCAN" "$@" 2>&1)" || rc=$?
  LAST_RC=$rc
}

assert_blocks() {
  local desc="$1"; shift
  run_scan "$@"
  if [[ "$LAST_RC" -eq 1 ]]; then
    echo "  PASS: $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (expected exit 1, got $LAST_RC)"
    FAIL=$((FAIL + 1))
  fi
}

assert_blocks_with() {
  local desc="$1" needle="$2"; shift 2
  run_scan "$@"
  if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "$needle"; then
    echo "  PASS: $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (expected exit 1 + finding containing '$needle', got exit $LAST_RC)"
    FAIL=$((FAIL + 1))
  fi
}

assert_passes() {
  local desc="$1"; shift
  run_scan "$@"
  if [[ "$LAST_RC" -eq 0 ]]; then
    echo "  PASS: $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (expected exit 0, got $LAST_RC)"
    FAIL=$((FAIL + 1))
  fi
}

assert_clean() {
  local desc="$1"; shift
  run_scan "$@"
  if [[ "$LAST_RC" -eq 0 ]] && echo "$LAST_OUTPUT" | grep -q "no findings"; then
    echo "  PASS: $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (expected exit 0 + no findings, got exit $LAST_RC)"
    [[ -n "$LAST_OUTPUT" ]] && echo "    output: $(echo "$LAST_OUTPUT" | tail -3)"
    FAIL=$((FAIL + 1))
  fi
}

assert_warns() {
  local desc="$1" needle="$2"; shift 2
  run_scan "$@"
  if [[ "$LAST_RC" -eq 0 ]] && echo "$LAST_OUTPUT" | grep -qF "$needle"; then
    echo "  PASS: $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (expected exit 0 + warning containing '$needle', got exit $LAST_RC)"
    FAIL=$((FAIL + 1))
  fi
}

assert_no_warning() {
  local desc="$1" needle="$2"; shift 2
  run_scan "$@"
  if [[ "$LAST_RC" -eq 0 ]] && ! echo "$LAST_OUTPUT" | grep -qF "$needle"; then
    echo "  PASS: $desc"
    PASS=$((PASS + 1))
  else
    echo "  FAIL: $desc (expected no '$needle' warning, but found it)"
    FAIL=$((FAIL + 1))
  fi
}

# Document known bugs — assert current (broken) behavior so tests pass today
# and will fail when the bug is fixed, prompting removal of the workaround.
assert_known_bug() {
  local bug_id="$1" desc="$2" expected_when_fixed="$3"; shift 3
  run_scan "$@"
  local actual_blocks=false
  [[ "$LAST_RC" -eq 1 ]] && actual_blocks=true

  if [[ "$expected_when_fixed" == "block" && "$actual_blocks" == "false" ]]; then
    echo "  BUG:  $desc [$bug_id — should block but doesn't]"
    BUGS=$((BUGS + 1))
  elif [[ "$expected_when_fixed" == "pass" && "$actual_blocks" == "true" ]]; then
    echo "  BUG:  $desc [$bug_id — should pass but blocks]"
    BUGS=$((BUGS + 1))
  else
    echo "  FIXED? $desc [$bug_id — behavior changed, review this test]"
    FAIL=$((FAIL + 1))
  fi
}

echo "=== security-scan.sh tests ==="
echo ""

# ---------------------------------------------------------------------------
# Infrastructure
# ---------------------------------------------------------------------------
echo "--- Infrastructure ---"

run_scan
if [[ "$LAST_RC" -eq 1 ]]; then echo "  PASS: no arguments exits 1"; PASS=$((PASS + 1))
else echo "  FAIL: no arguments exits 1 (got $LAST_RC)"; FAIL=$((FAIL + 1)); fi

run_scan "$TMPDIR_ROOT/nonexistent"
if [[ "$LAST_RC" -eq 1 ]]; then echo "  PASS: nonexistent dir exits 1"; PASS=$((PASS + 1))
else echo "  FAIL: nonexistent dir exits 1 (got $LAST_RC)"; FAIL=$((FAIL + 1)); fi

cap="$(mkcap)"
assert_clean "empty directory passes clean" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S1: eval / new Function
# ---------------------------------------------------------------------------
echo "--- S1: eval / new Function ---"

cap="$(mkcap)"; printf 'var x = eval(input);\n' > "$cap/app.js"
assert_blocks "eval() in code" "$cap"

cap="$(mkcap)"; printf 'var fn = new Function("return x");\n' > "$cap/app.js"
assert_blocks "new Function() in code" "$cap"

cap="$(mkcap)"; printf '// eval(input);\n' > "$cap/app.js"
assert_passes "eval in line comment is ignored" "$cap"

cap="$(mkcap)"; printf '// new Function("return x");\n' > "$cap/app.js"
assert_passes "new Function in line comment is ignored" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S2: Dynamic require
# ---------------------------------------------------------------------------
echo "--- S2: Dynamic require ---"

cap="$(mkcap)"; printf "var m = require(path + '/lib');\n" > "$cap/app.js"
assert_blocks "dynamic require with concatenation" "$cap"

cap="$(mkcap)"; printf "var m = require('lodash');\n" > "$cap/app.js"
assert_passes "static require is safe" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S3: innerHTML
# ---------------------------------------------------------------------------
echo "--- S3: innerHTML ---"

cap="$(mkcap)"; printf 'el.innerHTML = userInput;\n' > "$cap/app.js"
assert_blocks "innerHTML assignment" "$cap"

cap="$(mkcap)"; printf 'var x = el.innerHTML;\n' > "$cap/app.js"
assert_passes "innerHTML read is safe" "$cap"

cap="$(mkcap)"; printf '%s\n' \
  'const _$litType$ = 1;' \
  'static createElement(t,e){const s=g.createElement("template");return s.innerHTML=t,s}' \
  > "$cap/lit.js"
assert_passes "minified Lit template innerHTML is allowed" "$cap"

cap="$(mkcap)"; cat > "$cap/lit.js" <<'EOF'
const litHtml = "lit-html";
function createElement(html) {
  const el = document.createElement('template');
  el.innerHTML = html;
  return el;
}
EOF
assert_passes "unminified Lit template innerHTML is allowed" "$cap"

cap="$(mkcap)"; printf '%s\n' \
  'const _$litType$ = 1;' \
  'document.createElement("template").innerHTML = html;' \
  > "$cap/lit.js"
assert_passes "chained Lit template innerHTML is allowed" "$cap"

cap="$(mkcap)"; cat > "$cap/app.js" <<'EOF'
const _$litType$ = 1;
function createElement(html) {
  const el = document.createElement('template');
  el.innerHTML = html;
  return el;
}
document.getElementById('app').innerHTML = userInput;
EOF
assert_blocks "other innerHTML in a Lit file still blocks" "$cap"

cap="$(mkcap)"; printf '%s\n' \
  'const _$litType$=1;const s=g.createElement("template");return s.innerHTML=t;el.innerHTML=userInput;' \
  > "$cap/app.js"
assert_blocks "second innerHTML on the Lit line still blocks" "$cap"

cap="$(mkcap)"; printf '%s\n' \
  "const el = document.createElement('template');" \
  'el.innerHTML = userInput;' \
  > "$cap/app.js"
assert_blocks "template innerHTML without Lit still blocks" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S4: Hardcoded secrets
# ---------------------------------------------------------------------------
echo "--- S4: Hardcoded secrets ---"

cap="$(mkcap)"; printf 'var key = "AKIAIOSFODNN7EXAMPLE";\n' > "$cap/app.js"
assert_blocks "AWS access key" "$cap"

cap="$(mkcap)"; printf 'var tok = "ghp_aBcDeFgHiJkLmNoPqRsTuVwXyZ0123456789";\n' > "$cap/app.js"
assert_blocks "GitHub PAT" "$cap"

cap="$(mkcap)"; printf 'var t = "Bearer eyJhbGciOiJIUzI1NiJ9.xxxxx";\n' > "$cap/app.js"
assert_blocks "Bearer token" "$cap"

cap="$(mkcap)"; printf 'var s = "xoxb-1234567890-abcdef";\n' > "$cap/app.js"
assert_blocks "Slack token" "$cap"

cap="$(mkcap)"; printf 'var x = "sk_live_abc123defgh";\n' > "$cap/app.js"
assert_blocks "Stripe-style live key" "$cap"

cap="$(mkcap)"; printf 'var k = "-----BEGIN RSA PRIVATE KEY-----";\n' > "$cap/app.js"
assert_blocks "RSA private key header blocks" "$cap"

cap="$(mkcap)"; printf 'var k = "-----BEGIN PRIVATE KEY-----";\n' > "$cap/app.js"
assert_blocks "generic private key header blocks" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S5: Hardcoded secrets in XML
# ---------------------------------------------------------------------------
echo "--- S5: XML credentials ---"

cap="$(mkcap)"; printf '<cred><password>SuperSecretPasswordThatIsLong</password></cred>\n' > "$cap/svc.xml"
assert_blocks "long password in XML" "$cap"

cap="$(mkcap)"; printf '<cred><password>short</password></cred>\n' > "$cap/svc.xml"
assert_passes "short password in XML is safe (under 20 chars)" "$cap"

cap="$(mkcap)"; printf '<cred><password>PLACEHOLDER_CHANGEME_VALUE</password></cred>\n' > "$cap/svc.xml"
assert_passes "CHANGEME placeholder in XML is safe" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S6: Math.random
# ---------------------------------------------------------------------------
echo "--- S6: Math.random ---"

cap="$(mkcap)"; printf 'var r = Math.random();\n' > "$cap/app.js"
assert_warns "Math.random() warns" "Math.random()" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S7: Inline Authorization header (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S7: Inline Authorization ---"

cap="$(mkcap)"; printf "req.setRequestHeader('Authorization', token);\n" > "$cap/app.js"
assert_blocks "setRequestHeader Authorization blocks" "$cap"

cap="$(mkcap)"; printf "// req.setRequestHeader('Authorization', token);\n" > "$cap/app.js"
assert_passes "commented Authorization header is ignored" "$cap"

cap="$(mkcap)"; printf "/*\nreq.setRequestHeader('Authorization', token);\n*/\n" > "$cap/app.js"
assert_passes "multiline-commented Authorization header is ignored" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S8: Additional DOM sinks (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S8: Additional DOM sinks ---"

cap="$(mkcap)"; printf 'el.outerHTML = data;\n' > "$cap/app.js"
assert_blocks "outerHTML assignment detected" "$cap"

cap="$(mkcap)"; printf 'var x = el.outerHTML;\n' > "$cap/app.js"
assert_passes "outerHTML read is safe (no assignment)" "$cap"

cap="$(mkcap)"; printf "document['write'](html);\n" > "$cap/app.js"
assert_blocks "document write call detected" "$cap"

cap="$(mkcap)"; printf "document['writeln'](html);\n" > "$cap/app.js"
assert_blocks "document writeln call detected" "$cap"

cap="$(mkcap)"; printf 'el.insertAdjacentHTML("beforeend", data);\n' > "$cap/app.js"
assert_blocks "insertAdjacentHTML detected" "$cap"

cap="$(mkcap)"; printf '// el.outerHTML = data;\n' > "$cap/app.js"
assert_passes "outerHTML in comment is ignored" "$cap"

cap="$(mkcap)"; printf "// document['write'](html);\n" > "$cap/app.js"
assert_passes "document write in comment is ignored" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S9: ISML template injection (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S9: ISML template injection ---"

cap="$(mkcap)"; printf '<isprint value="${pdict.data}" encoding="off"/>\n' > "$cap/template.isml"
assert_blocks "encoding off detected" "$cap"

cap="$(mkcap)"; printf '<isprint value="${pdict.data}" encoding="htmlcontent"/>\n' > "$cap/template.isml"
assert_passes "proper encoding is safe" "$cap"

cap="$(mkcap)"; printf '<isprint value="${pdict.data}"/>\n' > "$cap/template.isml"
assert_passes "default encoding is safe" "$cap"

cap="$(mkcap)"
assert_passes "no ISML files in package — handled gracefully" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S10: Secret files in package (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S10: Secret files ---"

cap="$(mkcap)"; touch "$cap/.env"
assert_blocks "dotenv file detected" "$cap"

cap="$(mkcap)"; touch "$cap/production.env"
assert_blocks "named .env file detected" "$cap"

cap="$(mkcap)"; touch "$cap/server.key"
assert_blocks "key file detected" "$cap"

cap="$(mkcap)"; touch "$cap/cert.pem"
assert_blocks "PEM file detected" "$cap"

cap="$(mkcap)"; touch "$cap/keystore.p12"
assert_blocks "P12 file detected" "$cap"

cap="$(mkcap)"; touch "$cap/store.pfx"
assert_blocks "PFX file detected" "$cap"

cap="$(mkcap)"; touch "$cap/keys.jks"
assert_blocks "JKS file detected" "$cap"

cap="$(mkcap)"; printf 'readme\n' > "$cap/readme.md"; printf 'app()\n' > "$cap/app.js"
assert_passes "normal files don't trigger" "$cap"

cap="$(mkcap)"; printf '{}' > "$cap/data.json"
assert_passes "non-secret extensions safe" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S11: Raw HTTP outside service framework (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S11: Direct HTTPClient ---"

cap="$(mkcap)"; printf 'var c = new HTTPClient();\n' > "$cap/svc.js"
assert_blocks "direct HTTPClient usage" "$cap"

cap="$(mkcap)"; printf '// var c = new HTTPClient();\n' > "$cap/svc.js"
assert_passes "HTTPClient in line comment is ignored" "$cap"

cap="$(mkcap)"; printf '/* HTTPClient docs */\n' > "$cap/svc.js"
assert_passes "HTTPClient in block comment is ignored" "$cap"

cap="$(mkcap)"; printf 'LocalServiceRegistry.createService("my.svc", {});\n' > "$cap/svc.js"
assert_passes "service framework usage is safe" "$cap"

cap="$(mkcap)"; printf 'var c = new HTTPClient();\n' > "$cap/svc.ts"
assert_blocks "also detects in TypeScript" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S12: Sensitive data in logs (WARN)
# ---------------------------------------------------------------------------
echo "--- S12: Sensitive data in logs ---"

cap="$(mkcap)"; printf 'Logger.info("password=" + password);\n' > "$cap/app.js"
assert_warns "PII field name in Logger" "Possible PII" "$cap"

cap="$(mkcap)"; printf 'Logger.error("creditCard: " + card);\n' > "$cap/app.js"
assert_warns "creditCard field in Logger" "Possible PII" "$cap"

cap="$(mkcap)"; printf 'log.debug("ssn=" + val);\n' > "$cap/app.js"
assert_warns "ssn via log.debug" "Possible PII" "$cap"

cap="$(mkcap)"; printf 'Logger.info("Request processed successfully");\n' > "$cap/app.js"
assert_no_warning "no PII field names" "Possible PII" "$cap"

cap="$(mkcap)"; printf 'Logger.info("password policy updated");\n' > "$cap/app.js"
assert_warns "false positive acceptable — WARN only" "Possible PII" "$cap"

cap="$(mkcap)"; printf '// Logger.info("password=" + pw);\n' > "$cap/app.js"
assert_no_warning "commented out is ignored" "Possible PII" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S13: Blocking/sleep in hooks (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S13: Blocking/sleep in hooks ---"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { setTimeout(fn, 5000); } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_blocks "setTimeout in hook" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { setInterval(poll, 1000); } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_blocks "setInterval in hook" "$cap"

cap="$(mkcap)"; printf 'setTimeout(fn, 100);\n' > "$cap/util.js"
assert_passes "setTimeout outside hooks is not checked" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { return compute(); } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_passes "clean hook passes" "$cap"

cap="$(mkcap)"; printf 'setTimeout(fn, 100);\n' > "$cap/app.js"
assert_passes "HOOKS_FILES empty, S13 skipped" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S14: Unbounded loops (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S14: Unbounded loops ---"

cap="$(mkcap)"; printf 'while(true) { doWork(); }\n' > "$cap/app.js"
assert_blocks "while-true without break" "$cap"

cap="$(mkcap)"; printf 'for(;;) { process(); }\n' > "$cap/app.js"
assert_blocks "for-ever without break" "$cap"

cap="$(mkcap)"; printf 'while(true) { if (done) break; doWork(); }\n' > "$cap/app.js"
assert_passes "while-true with break within 20 lines" "$cap"

cap="$(mkcap)"; printf 'for(;;) { if (x) return result; work(); }\n' > "$cap/app.js"
assert_passes "for-ever with return within 20 lines" "$cap"

cap="$(mkcap)"; printf '// while(true) { }\n' > "$cap/app.js"
assert_passes "loop in line comment is ignored" "$cap"

cap="$(mkcap)"; printf 'while (condition) { work(); }\n' > "$cap/app.js"
assert_passes "bounded loop is not flagged" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S15: Missing rate limiting / circuit breaker (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S15: Rate limiting / circuit breaker ---"

# Test 1: tax domain missing rate limiting
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"tax"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "tax"; then
  echo "  PASS: tax app missing rate limiting — blocks with tax ideal values"
  PASS=$((PASS + 1))
else
  echo "  FAIL: tax app missing rate limiting (expected block + tax in output, got exit $LAST_RC)"
  FAIL=$((FAIL + 1))
fi

# Test 2: payment domain missing circuit breaker
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"payment"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>10000</timeout-millis><rate-limit-enabled>true</rate-limit-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "payment"; then
  echo "  PASS: payment app missing circuit breaker — blocks with payment ideal values"
  PASS=$((PASS + 1))
else
  echo "  FAIL: payment app missing circuit breaker (expected block + payment in output, got exit $LAST_RC)"
  FAIL=$((FAIL + 1))
fi

# Test 2b: giftcard domain uses the payment profile (moves money)
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"giftcard"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>10000</timeout-millis><rate-limit-enabled>true</rate-limit-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "giftcard" && echo "$LAST_OUTPUT" | grep -qF "<rate-limit-calls>50</rate-limit-calls>"; then
  echo "  PASS: giftcard app missing circuit breaker — blocks with payment ideal values"
  PASS=$((PASS + 1))
else
  echo "  FAIL: giftcard app missing circuit breaker (expected block + payment ideal values, got exit $LAST_RC)"
  FAIL=$((FAIL + 1))
fi

# Test 2c: oms domain has its own profile (10s timeout, 100 calls/s, cb-calls 5)
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"oms"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>10000</timeout-millis><rate-limit-enabled>true</rate-limit-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "oms" && echo "$LAST_OUTPUT" | grep -qF "<rate-limit-calls>100</rate-limit-calls>" && echo "$LAST_OUTPUT" | grep -qF "<cb-calls>5</cb-calls>"; then
  echo "  PASS: oms app missing circuit breaker — blocks with oms ideal values"
  PASS=$((PASS + 1))
else
  echo "  FAIL: oms app missing circuit breaker (expected block + oms ideal values, got exit $LAST_RC)"
  FAIL=$((FAIL + 1))
fi

# Test 3: shipping domain missing both
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"shipping"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "shipping"; then
  echo "  PASS: shipping app missing both — blocks with shipping ideal values"
  PASS=$((PASS + 1))
else
  echo "  FAIL: shipping app missing both (expected block + shipping in output, got exit $LAST_RC)"
  FAIL=$((FAIL + 1))
fi

# Test 4: non-provider domain (loyalty) missing both
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"loyalty"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>10000</timeout-millis></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "loyalty"; then
  echo "  PASS: loyalty app missing both — blocks with default ideal values"
  PASS=$((PASS + 1))
else
  echo "  FAIL: loyalty app missing both (expected block + loyalty in output, got exit $LAST_RC)"
  FAIL=$((FAIL + 1))
fi

# Test 5: fully configured profile passes
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"tax"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis><rate-limit-enabled>true</rate-limit-enabled><circuit-breaker-enabled>true</circuit-breaker-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_passes "fully configured profile passes" "$cap"

# Test 6: shorthand cb-enabled accepted
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"tax"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis><rate-limit-enabled>true</rate-limit-enabled><cb-enabled>true</cb-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_passes "shorthand cb-enabled accepted" "$cap"

# Test 7: explicit false still blocks
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"tax"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis><rate-limit-enabled>false</rate-limit-enabled><circuit-breaker-enabled>true</circuit-breaker-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_blocks "explicit false still blocks (strict)" "$cap"

# Test 8: rate-limit but no circuit breaker
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"tax"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis><rate-limit-enabled>true</rate-limit-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_blocks "missing circuit breaker blocks" "$cap"

# Test 9: circuit breaker but no rate limiting
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '{"domain":"tax"}\n' > "$cap/commerce-app.json"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis><circuit-breaker-enabled>true</circuit-breaker-enabled></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_blocks "missing rate limiting blocks" "$cap"

# Test 10: uninstall dir skipped
cap="$(mkcap)"; mkdir -p "$cap/impex/uninstall"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis></service-profile>\n' > "$cap/impex/uninstall/services.xml"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' >> "$cap/impex/uninstall/services.xml"
assert_passes "service profile in uninstall dir skipped" "$cap"

# Test 11: no service-profile tag — file skipped
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '<services><service-credential service-id="MySvc"/></services>\n' > "$cap/impex/install/creds.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/creds.xml"
assert_passes "file without service-profile skipped" "$cap"

# Test 12: no commerce-app.json — still blocks with default ideal values
cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis></service-profile>\n' > "$cap/impex/install/services.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]] && echo "$LAST_OUTPUT" | grep -qF "All others"; then
  echo "  PASS: no commerce-app.json — blocks with default ideal values"
  PASS=$((PASS + 1))
else
  echo "  FAIL: no commerce-app.json (expected block + 'All others' in output, got exit $LAST_RC)"
  FAIL=$((FAIL + 1))
fi

echo ""

# ---------------------------------------------------------------------------
# S16: Session object access (WARN)
# ---------------------------------------------------------------------------
echo "--- S16: Session object access ---"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf "exports.calculate = function() { try { var S = require('dw/system/Session'); } catch(e) {} };\n" > "$cap/hooks/tax.js"
assert_warns "Session import in hook" "Session access" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { var t = session.privacy.token; } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_warns "session.privacy access in hook" "Session access" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { var d = session.custom.data; } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_warns "session.custom access in hook" "Session access" "$cap"

cap="$(mkcap)"; printf "var S = require('dw/system/Session');\n" > "$cap/util.js"
assert_no_warning "Session outside hooks is not checked" "Session access" "$cap"

cap="$(mkcap)"; printf "var S = require('dw/system/Session');\n" > "$cap/util.js"
assert_passes "HOOKS_FILES empty, S16 skipped" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { return compute(); } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_no_warning "clean hook has no session warning" "Session access" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S17: BM guard.ensure without 'csrf' on state-changing method (WARN)
# ---------------------------------------------------------------------------
echo "--- S17: BM CSRF ---"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers"
printf "server.get('Show', guard.ensure(['get','https','loggedIn']), function(req, res, next){});\n" > "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers/AvaTaxAdmin.js"
assert_passes "BM guard.ensure with only 'get' does not warn" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers"
printf "server.post('Save', guard.ensure(['post','https','loggedIn']), function(req, res, next){});\n" > "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers/AvaTaxAdmin.js"
assert_warns "BM guard.ensure with 'post' but no 'csrf' warns" "BM guard.ensure" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers"
printf "server.post('Save', guard.ensure(['post','https','csrf','loggedIn']), function(req, res, next){});\n" > "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers/AvaTaxAdmin.js"
assert_no_warning "BM guard.ensure with 'post' and 'csrf' does not warn" "BM guard.ensure" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers"
printf "server.put('Update', guard.ensure(['put','https']), function(req, res, next){});\n" > "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers/AvaTaxAdmin.js"
assert_warns "BM guard.ensure with 'put' but no 'csrf' warns" "BM guard.ensure" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers"
printf "server.patch('Patch', guard.ensure(['patch','https']), function(req, res, next){});\n" > "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers/AvaTaxAdmin.js"
assert_warns "BM guard.ensure with 'patch' but no 'csrf' warns" "BM guard.ensure" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers"
printf "server.delete('Purge', guard.ensure(['delete','https']), function(req, res, next){});\n" > "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers/AvaTaxAdmin.js"
assert_warns "BM guard.ensure with 'delete' but no 'csrf' warns" "BM guard.ensure" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/site_cartridges/int_avatax/cartridge/controllers"
printf "server.post('Save', guard.ensure(['post','https','loggedIn']), function(req, res, next){});\n" > "$cap/cartridges/site_cartridges/int_avatax/cartridge/controllers/Site.js"
assert_no_warning "storefront (non-BM) guard.ensure with 'post' does not warn (scoped to BM only)" "BM guard.ensure" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers"
printf "// server.post('Save', guard.ensure(['post','https','loggedIn']), function(req, res, next){});\n" > "$cap/cartridges/bm_cartridges/bm_avatax/cartridge/controllers/AvaTaxAdmin.js"
assert_no_warning "commented BM guard.ensure is ignored" "BM guard.ensure" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S18: Raw error/response objects stringified into logs (WARN)
# ---------------------------------------------------------------------------
echo "--- S18: Raw error/response in logs ---"

cap="$(mkcap)"; printf "logger.error('AvaTax API call failed: ' + JSON.stringify(response.details));\n" > "$cap/app.js"
assert_warns "JSON.stringify(response...) in logger.error warns" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "Logger.warn('Failed: ' + JSON.stringify(err));\n" > "$cap/app.js"
assert_warns "JSON.stringify(err) in Logger.warn warns" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "log.debug('svc: ' + JSON.stringify(svcResponse));\n" > "$cap/app.js"
assert_warns "JSON.stringify(svcResponse) in log.debug warns" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "logger.info('svc: ' + JSON.stringify(result));\n" > "$cap/app.js"
assert_warns "JSON.stringify(result) in logger.info warns" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "log.trace('svc: ' + JSON.stringify(svcResult));\n" > "$cap/app.js"
assert_warns "JSON.stringify(svcResult) in log.trace warns" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "Logger.error('svc: ' + JSON.stringify(error));\n" > "$cap/app.js"
assert_warns "JSON.stringify(error) in Logger.error warns" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "logger.warn('svc: ' + JSON.stringify(e));\n" > "$cap/app.js"
assert_warns "JSON.stringify(e) in logger.warn warns" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "logger.error('AvaTax API call failed: ' + error.message);\n" > "$cap/app.js"
assert_no_warning "logger with error.message does not warn" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "var payload = JSON.stringify(err);\nlogger.info('ok');\n" > "$cap/app.js"
assert_no_warning "JSON.stringify outside a log call does not warn" "Raw error/response" "$cap"

cap="$(mkcap)"; printf "// logger.error('x: ' + JSON.stringify(err));\n" > "$cap/app.js"
assert_no_warning "commented log with JSON.stringify(err) is ignored" "Raw error/response" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S19: encodeURI with concatenation / template-literal args (WARN)
# ---------------------------------------------------------------------------
echo "--- S19: encodeURI misuse ---"

cap="$(mkcap)"; printf "var u = encodeURI('/api/' + userInput);\n" > "$cap/app.js"
assert_warns "encodeURI with '+' concatenation warns" "encodeURI()" "$cap"

cap="$(mkcap)"; printf 'var u = encodeURI(`/api/${userInput}`);\n' > "$cap/app.js"
assert_warns "encodeURI with template-literal interpolation warns" "encodeURI()" "$cap"

cap="$(mkcap)"; printf "var u = encodeURI('/api/static/path');\n" > "$cap/app.js"
assert_no_warning "encodeURI with static string does not warn" "encodeURI()" "$cap"

cap="$(mkcap)"; printf "var u = encodeURIComponent(userInput + '/x');\n" > "$cap/app.js"
assert_no_warning "encodeURIComponent (not encodeURI) does not warn" "encodeURI()" "$cap"

cap="$(mkcap)"; printf "// var u = encodeURI('/api/' + userInput);\n" > "$cap/app.js"
assert_no_warning "commented encodeURI is ignored" "encodeURI()" "$cap"

echo ""

# ---------------------------------------------------------------------------
# S20: Site preference credentials used for authentication (BLOCK)
# ---------------------------------------------------------------------------
echo "--- S20: Site preference credentials ---"

S20_MSG="Secret value stored in or read from Site preferences — remove it; use ecom service credentials/LocalServiceRegistry for authentication secrets"

cap="$(mkcap)"
cat > "$cap/preferences.xml" <<'EOF'
<metadata>
  <type-extension type-id="SitePreferences">
    <custom-attribute-definitions>
      <attribute-definition attribute-id="zenkraftMasterAPIKey">
        <type>password</type>
      </attribute-definition>
    </custom-attribute-definitions>
  </type-extension>
</metadata>
EOF
cat > "$cap/service.js" <<'EOF'
var apiKey = Site.current.getCustomPreferenceValue('zenkraftMasterAPIKey');
svc.addHeader('zkkey', apiKey);
EOF
assert_blocks_with "Zenkraft-shaped password preference and zkkey use blocks" "$S20_MSG" "$cap"

cap="$(mkcap)"
cat > "$cap/service.ds" <<'EOF'
var token = Site.current.getCustomPreferenceValue("vendorAuthToken");
EOF
assert_blocks_with "literal secret Site preference read blocks" "$S20_MSG" "$cap"

cap="$(mkcap)"; printf "var mode = Site.current.getCustomPreferenceValue('vendorTokenMode');\n" > "$cap/service.js"
assert_passes "Site preference with token in the middle does not block" "$cap"

cap="$(mkcap)"
cat > "$cap/service.js" <<'EOF'
svc.setHeader('Authorization', Site.current.getCustomPreferenceValue('vendorMode'));
EOF
assert_passes "ordinary preference used in Authorization does not match S20" "$cap"

cap="$(mkcap)"
cat > "$cap/service.js" <<'EOF'
var value = Site.current.getCustomPreferenceValue('vendorMode');
svc.addHeader('X-API-Key', value);
EOF
assert_passes "ordinary preference used in API key header does not match S20" "$cap"

for preference_id in \
  vendorSecret vendorToken vendorPassword vendorPasswd vendorCredential \
  vendorApiKey vendorAPISecret vendorClientSecret; do
  cap="$(mkcap)"
  printf '<metadata><type-extension type-id="SitePreferences"><attribute-definition attribute-id="%s"><type>password</type></attribute-definition></type-extension></metadata>\n' "$preference_id" > "$cap/preferences.xml"
  assert_blocks_with "password SitePreferences attribute '$preference_id' blocks" "$S20_MSG" "$cap"
done

cap="$(mkcap)"
cat > "$cap/preferences.xml" <<'EOF'
<metadata>
  <type-extension
      custom-flag='ignored'
      type-id='SitePreferences'>
    <attribute-definition
        mandatory-flag='false'
        attribute-id='vendorSigningSecret'>
      <display-name>Signing secret</display-name>
      <type>
        password
      </type>
    </attribute-definition>
  </type-extension>
</metadata>
EOF
assert_blocks_with "multiline reordered single-quoted SitePreferences XML blocks" "$S20_MSG" "$cap"

cap="$(mkcap)"
cat > "$cap/preferences.xml" <<'EOF'
<metadata>
  <type-extension type-id="Product">
    <attribute-definition attribute-id="vendorApiSecret"><type>password</type></attribute-definition>
  </type-extension>
  <type-extension type-id="SitePreferences">
    <attribute-definition attribute-id="vendorEnabled"><type>boolean</type></attribute-definition>
  </type-extension>
</metadata>
EOF
assert_passes "password attribute outside SitePreferences does not block" "$cap"

cap="$(mkcap)"
cat > "$cap/preferences.xml" <<'EOF'
<metadata>
  <!--
  <type-extension type-id="SitePreferences">
    <attribute-definition attribute-id="vendorApiSecret"><type>password</type></attribute-definition>
  </type-extension>
  -->
</metadata>
EOF
assert_passes "credential preference in XML comment is ignored" "$cap"

for preference_id in vendorPublicKey vendorKey vendorTokenMode vendorTokenizationId vendorTokenizationEnabled vendorMonkey vendorKeynote; do
  cap="$(mkcap)"
  printf '<metadata><type-extension type-id="SitePreferences"><attribute-definition attribute-id="%s"><type>password</type></attribute-definition></type-extension></metadata>\n' "$preference_id" > "$cap/preferences.xml"
  assert_passes "non-secret password preference '$preference_id' does not block" "$cap"
done

cap="$(mkcap)"
cat > "$cap/service.js" <<'EOF'
// var key = Site.current.getCustomPreferenceValue('vendorApiKey');
// svc.addHeader('zkkey', key);
/*
var token = Site.current.getCustomPreferenceValue('vendorAuthToken');
svc.setHeader('Authorization', token);
*/
EOF
assert_passes "commented getter and authentication sinks are ignored" "$cap"

cap="$(mkcap)"
cat > "$cap/service.js" <<'EOF'
var color = Site.current.getCustomPreferenceValue('vendorThemeColor');
svc.addHeader('X-Theme', color);
EOF
assert_passes "ordinary preference in ordinary header does not block" "$cap"

cap="$(mkcap)"
cat > "$cap/service.js" <<'EOF'
var key = Site.current.getCustomPreferenceValue('vendorApiKey');
svc.addHeader('X-Correlation-Key', key);
EOF
assert_blocks_with "secret preference read blocks regardless of later use" "$S20_MSG" "$cap"

cap="$(mkcap)"
cat > "$cap/service.js" <<'EOF'
var LocalServiceRegistry = require('dw/svc/LocalServiceRegistry');
var service = LocalServiceRegistry.createService('vendor.api', {
    createRequest: function (svc) {
        var user = svc.configuration.credential.getUser();
        var password = svc.configuration.credential.getPassword();
        svc.addHeader('Authorization', user + ':' + password);
    }
});
EOF
assert_passes "LocalServiceRegistry service credentials are allowed" "$cap"

# String-typed secret preference — the shape the old site-preferences skill
# generated. BM won't mask it, so a secret-like ID must block regardless of type.
cap="$(mkcap)"
cat > "$cap/preferences.xml" <<'EOF'
<metadata>
  <type-extension type-id="SitePreferences">
    <attribute-definition attribute-id="vendorApiKey"><type>string</type></attribute-definition>
  </type-extension>
</metadata>
EOF
assert_blocks_with "string-typed secret SitePreferences attribute blocks" "$S20_MSG" "$cap"

# Non-secret string-typed preference must still pass (type is no longer the gate).
cap="$(mkcap)"
cat > "$cap/preferences.xml" <<'EOF'
<metadata>
  <type-extension type-id="SitePreferences">
    <attribute-definition attribute-id="vendorThemeColor"><type>string</type></attribute-definition>
  </type-extension>
</metadata>
EOF
assert_passes "non-secret string-typed SitePreferences attribute does not block" "$cap"

# Malformed SitePreferences XML must fail closed — xmllint cannot parse it, so a
# secret pref would otherwise slip through the xpath silently.
cap="$(mkcap)"
cat > "$cap/preferences.xml" <<'EOF'
<metadata>
  <type-extension type-id="SitePreferences">
    <attribute-definition attribute-id="vendorApiSecret"><type>password</type>
  </type-extension>
</metadata>
EOF
assert_blocks_with "malformed SitePreferences XML fails closed" "$S20_MSG" "$cap"

# Malformed XML that does not mention SitePreferences is not S20's concern.
cap="$(mkcap)"
cat > "$cap/random.xml" <<'EOF'
<metadata>
  <type-extension type-id="Product">
    <attribute-definition attribute-id="color"><type>string</type>
  </type-extension>
</metadata>
EOF
assert_passes "malformed non-SitePreferences XML does not trigger S20" "$cap"

echo ""

# ---------------------------------------------------------------------------
# P1: Service profile timeout (BLOCK)
# ---------------------------------------------------------------------------
echo "--- P1: Service profile timeout ---"

cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '<service-profile service-id="MySvc"><rate-limit-enabled>true</rate-limit-enabled><circuit-breaker-enabled>true</circuit-breaker-enabled></service-profile>\n' > "$cap/impex/install/profiles.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/profiles.xml"
assert_blocks "service profile without timeout-millis blocks" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '<service-profile service-id="MySvc"><timeout-millis>5000</timeout-millis><rate-limit-enabled>true</rate-limit-enabled><circuit-breaker-enabled>true</circuit-breaker-enabled></service-profile>\n' > "$cap/impex/install/profiles.xml"
mkdir -p "$cap/impex/uninstall"
printf '<services mode="delete"><service-credential service-id="MySvc" mode="delete"/></services>\n' > "$cap/impex/uninstall/profiles.xml"
assert_passes "service profile with timeout passes" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/impex/uninstall"
printf '<service-profile service-id="MySvc"/>\n' > "$cap/impex/uninstall/profiles.xml"
assert_no_warning "service profile in uninstall dir is skipped" "Service profile missing" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Q1: Hook script existence
# ---------------------------------------------------------------------------
echo "--- Q1: Hook script existence ---"

cap="$(mkcap)"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
assert_blocks "missing hook script blocks" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { run(); } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_passes "existing hook script with export + try/catch passes" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Q2: Hook function exported (BLOCK)
# ---------------------------------------------------------------------------
echo "--- Q2: Hook function export ---"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'function calculate() { try { run(); } catch(e) {} }\n' > "$cap/hooks/tax.js"
assert_blocks "unexported hook function blocks" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { run(); } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_no_warning "exported hook function — no export warning" "expects export" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Q3: Error handling in hooks (BLOCK)
# ---------------------------------------------------------------------------
echo "--- Q3: Hook error handling ---"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { return 1; };\n' > "$cap/hooks/tax.js"
assert_blocks "hook without try/catch blocks" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { run(); } catch(e) {} };\n' > "$cap/hooks/tax.js"
assert_no_warning "hook with try/catch — no error handling warning" "no try/catch" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Q4: Install/uninstall service symmetry
# ---------------------------------------------------------------------------
echo "--- Q4: Service install/uninstall symmetry ---"

cap="$(mkcap)"; mkdir -p "$cap/impex/install"
printf '<services><service-credential service-id="svc1"/></services>\n' > "$cap/impex/install/services.xml"
assert_blocks "install without uninstall blocks" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/impex/install" "$cap/impex/uninstall"
printf '<services><service-credential service-id="svc1"/></services>\n' > "$cap/impex/install/services.xml"
printf '<services><service-credential service-id="svc1"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_blocks "uninstall without mode=delete blocks" "$cap"

cap="$(mkcap)"; mkdir -p "$cap/impex/install" "$cap/impex/uninstall"
printf '<services><service-credential service-id="svc1"/></services>\n' > "$cap/impex/install/services.xml"
printf '<services mode="delete"><service-credential service-id="svc1" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_passes "matching install/uninstall with mode=delete passes" "$cap"

# Q4 service ID mismatch now blocks
cap="$(mkcap)"; mkdir -p "$cap/impex/install" "$cap/impex/uninstall"
printf '<services><service-credential service-id="svc1"/><service-credential service-id="svc2"/></services>\n' > "$cap/impex/install/services.xml"
printf '<services mode="delete"><service-credential service-id="svc1" mode="delete"/></services>\n' > "$cap/impex/uninstall/services.xml"
assert_blocks "service ID in install but missing from uninstall blocks" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Q5: SITEID placeholder (BLOCK)
# ---------------------------------------------------------------------------
echo "--- Q5: SITEID placeholder ---"

cap="$(mkcap)"; printf '<site site-id="MySite"><prefs/></site>\n' > "$cap/prefs.xml"
assert_blocks "hardcoded site-id blocks" "$cap"

cap="$(mkcap)"; printf '<site site-id="SITEID"><prefs/></site>\n' > "$cap/prefs.xml"
assert_no_warning "SITEID placeholder — no site-id warning" "Hardcoded site-id" "$cap"

cap="$(mkcap)"; printf '<context site-id="Sites"/>\n' > "$cap/jobs.xml"
assert_passes "BM organization site-id Sites is allowed" "$cap"

cap="$(mkcap)"; printf '<context site-id="Sites-Site"/>\n' > "$cap/jobs.xml"
assert_blocks "domain-style site-id Sites-Site still blocks" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Q6: Absolute paths (BLOCK)
# ---------------------------------------------------------------------------
echo "--- Q6: Absolute paths ---"

cap="$(mkcap)"; printf "var p = '/tmp/data';\n" > "$cap/app.js"
assert_blocks "absolute /tmp/ path blocks" "$cap"

cap="$(mkcap)"; printf "var p = './data';\n" > "$cap/app.js"
assert_no_warning "relative path — no absolute path warning" "Absolute path" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Q7: console.log (BLOCK)
# ---------------------------------------------------------------------------
echo "--- Q7: console.log ---"

cap="$(mkcap)"; printf 'console.log("debug");\n' > "$cap/cart.js"
assert_blocks "console.log blocks" "$cap"

cap="$(mkcap)"; printf 'console.debug("test");\n' > "$cap/cart.js"
assert_blocks "console.debug blocks" "$cap"

cap="$(mkcap)"; printf '// console.log("commented out");\n' > "$cap/cart.js"
assert_passes "console.log in line comment is ignored" "$cap"

echo ""

# ---------------------------------------------------------------------------
# Combination: warnings don't block, one block + warn = exit 1
# ---------------------------------------------------------------------------
echo "--- Combination ---"

# Multiple warnings don't block (Math.random + session in hook)
cap="$(mkcap)"; mkdir -p "$cap/hooks"
printf '{"hooks":[{"name":"sfcc.app.tax.calculate","script":"./hooks/tax.js"}]}\n' > "$cap/hooks.json"
printf 'exports.calculate = function() { try { var r = Math.random(); var t = session.privacy.token; return r; } catch(e) {} };\n' > "$cap/hooks/tax.js"
run_scan "$cap"
if [[ "$LAST_RC" -eq 0 ]]; then echo "  PASS: multiple WARNs don't block (exit 0)"; PASS=$((PASS + 1))
else echo "  FAIL: multiple WARNs don't block (expected exit 0, got $LAST_RC)"; FAIL=$((FAIL + 1)); fi

# One BLOCK + one WARN = exit 1
cap="$(mkcap)"; printf 'var r = Math.random();\nvar x = eval("code");\n' > "$cap/app.js"
run_scan "$cap"
if [[ "$LAST_RC" -eq 1 ]]; then echo "  PASS: one BLOCK + one WARN = exit 1"; PASS=$((PASS + 1))
else echo "  FAIL: one BLOCK + one WARN = exit 1 (got $LAST_RC)"; FAIL=$((FAIL + 1)); fi

# Empty CAP directory
cap="$(mkcap)"
assert_clean "empty dir is clean" "$cap"

echo ""
echo "=== Results: $PASS passed, $FAIL failed, $BUGS known bugs ==="
[[ "$FAIL" -eq 0 ]]
