#!/usr/bin/env bash
# Redaction: nothing secret may reach the store.
# The fake secrets below are assembled at run time from pieces, so no file in this
# repo contains a whole key (and ./check's secret scan stays clean).
. "$(dirname "$0")/lib.sh"

SK='sk'; GH='ghp'; PAT='github_pat'; AK='AKIA'; XOX='xoxb'; AT='@'; BEARER='Bearer'
PEM_BEGIN='-----BEGIN RSA PRIVATE'; PEM_END='-----END RSA PRIVATE'

ENV_TEXT='API_KEY=abcd1234efgh5678
export DB_PASSWORD="postgres"
NODE_ENV=production
PORT=3000
DEBUG=true
SESSION_SECRET='"'"'s3cr3t-value-xyz'"'"'
APP_URL=http://localhost:3000
# COMMENTED=should-not-matter-123'

r() { jql -n -r --arg t "$1" --arg e "$ENV_TEXT" 'include "redact"; $t | redact($e)'; }

# .env values
assert_not_contains "env value with digits" "$(r 'the key is abcd1234efgh5678 ok')" "abcd1234efgh5678"
assert_not_contains "quoted env value, secret key name" "$(r 'login with postgres please')" "postgres"
assert_not_contains "single-quoted env value" "$(r 'secret s3cr3t-value-xyz here')" "s3cr3t-value-xyz"
assert_contains "benign env value kept" "$(r "don't deploy to production on fridays")" "production"
assert_contains "port number kept" "$(r 'the dev server runs on 3000')" "3000"
assert_contains "localhost url kept" "$(r 'open http://localhost:3000 in the browser')" "http://localhost:3000"

# token shapes, with no .env
t() { jql -n -r --arg t "$1" 'include "redact"; $t | redact("")'; }
assert_not_contains "anthropic key" "$(t "use $SK-ant-api03-abcdefghijklmnopqrstuvwxyz0123")" "api03-abcdefgh"
assert_not_contains "openai-style key" "$(t "key $SK-proj1234567890abcdefghijkl")" "proj1234567890"
assert_not_contains "github token" "$(t "token ${GH}_abcdefghijklmnopqrstuvwxyz0123456789")" "_abcdefghijkl"
assert_not_contains "github pat" "$(t "${PAT}_11ABCDEFG0123456789_abcdefghijk")" "11ABCDEFG0123456789"
assert_not_contains "aws key id" "$(t "${AK}IOSFODNN7EXAMPLE is the id")" "IOSFODNN7EXAMPLE"
assert_not_contains "slack token" "$(t "$XOX-1234567890-abcdefghij")" "1234567890-abcdefghij"
assert_not_contains "stripe key" "$(t "${SK}_live_abcdefghijklmnop1234")" "abcdefghijklmnop1234"
assert_not_contains "google api key" "$(t 'AIzaSyA1234567890abcdefghijklmnopqrstuv')" "SyA1234567890"
assert_not_contains "jwt" "$(t 'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.dozjgNryP4J3jVmNHl0w5N_XgL0n3I9PlFUP0THsR8U')" "eyJhbGciOiJIUzI1NiJ9"
assert_not_contains "private key" "$(t "$PEM_BEGIN KEY-----
MIIEpAIBAAKCAQEA1234
$PEM_END KEY-----")" "MIIEpAIBAAKCAQEA1234"
assert_not_contains "url credentials" "$(t "postgres://admin:hunter2${AT}db.example.com/app")" "hunter2"
assert_contains "url host kept" "$(t "postgres://admin:hunter2${AT}db.example.com/app")" "db.example.com"
assert_not_contains "bearer header" "$(t "curl -H \"Authorization: $BEARER abcdefghijklmnop123456\"")" "abcdefghijklmnop123456"
assert_not_contains "password flag" "$(t 'mysql --password=hunter22 -u root')" "hunter22"
assert_not_contains "ENV style assignment" "$(t 'set GITHUB_TOKEN=whatever1 first')" "whatever1"
assert_not_contains "lowercase assignment" "$(t 'api_key = "zzz-yyy-xxx"')" "zzz-yyy-xxx"
assert_not_contains "high entropy" "$(t 'value Zk3Pq9Lm2Xv8Rt5Yw1Nb7Hc4Jd6Fg0Ss is random')" "Zk3Pq9Lm2Xv8Rt5Yw1Nb7Hc4Jd6Fg0Ss"

# ordinary text survives
keep='Use pnpm, not npm. Run tests with `pnpm test -- --run` in src/components/CheckoutButton.tsx'
assert_eq "plain rule text unchanged" "$(t "$keep")" "$keep"
assert_eq "git sha unchanged" "$(t 'reverted in 3f2a9c1d8e7b6a5f4e3d2c1b0a9f8e7d6c5b4a39')" 'reverted in 3f2a9c1d8e7b6a5f4e3d2c1b0a9f8e7d6c5b4a39'
assert_eq "password prose unchanged" "$(t 'never log the password reset link')" 'never log the password reset link'
assert_eq "non-ascii unchanged" "$(t 'Taner Topaç said: ünïcode stays')" 'Taner Topaç said: ünïcode stays'

# redact_all walks every string in a document
doc="$(jql -c --arg e "$ENV_TEXT" --arg gh "${GH}_abcdefghijklmnopqrstuvwxyz0123456789" -n \
  'include "redact"; {a: "x abcd1234efgh5678", b: [{c: $gh}], n: 3} | redact_all($e)')"
assert_not_contains "nested string redacted (env)" "$doc" "abcd1234efgh5678"
assert_not_contains "nested string redacted (token)" "$doc" "_abcdefghijkl"
assert_contains "numbers kept" "$doc" '"n":3'

finish
