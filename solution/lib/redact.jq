# redact.jq: strip secrets from text before anything is written to disk.
# Every write to the rule store goes through redact_all. jq 1.6+.

# Key names whose values are secret whatever they look like.
# (Other *_URL values are caught when they aren't benign, and user:pass@ in any URL is always redacted.)
def _secret_key:
  test("(SECRET|TOKEN|PASS|PWD|KEY|AUTH|CRED|PRIVATE|SALT|DSN|SESSION|COOKIE|SIGNATURE|CERT|DATABASE_URL|REDIS_URL|MONGO)"; "i");

# Values too ordinary to treat as secrets when their key name says nothing.
def _benign:
  test("^(true|false|yes|no|on|off|null|none|nil|undefined)$"; "i")
  or test("^[0-9.:]+$")
  or test("^[a-z]+$")
  or test("^https?://(localhost|127\\.0\\.0\\.1|0\\.0\\.0\\.0)([:/]|$)");

# The values in .env-style text that must never be written anywhere.
# Longest first, so a value that contains another one is replaced whole.
def env_secrets($envtext):
  [ $envtext | split("\n")[]
    | sub("^\\s*export\\s+"; "")
    | capture("^\\s*(?<k>[A-Za-z_][A-Za-z0-9_.-]*)\\s*=\\s*(?<v>.*?)\\s*$")
    | .k as $k
    | .v
    | (., (if test("^\".*\"$") or test("^'.*'$") then .[1:-1] else empty end), sub("\\s+#.*$"; ""))
    | select(length >= 4)
    | select(($k | _secret_key) or ((length >= 6) and (_benign | not))) ]
  | unique | sort_by(-length);

# Well-known token and key shapes.
def _token_patterns: [
  "-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----[\\s\\S]*?(-----END [A-Z0-9 ]*PRIVATE KEY-----|\\z)",
  "sk-(ant-)?[A-Za-z0-9_-]{20,}",
  "(ghp|gho|ghs|ghu|ghr)_[A-Za-z0-9]{20,}",
  "github_pat_[A-Za-z0-9_]{20,}",
  "glpat-[A-Za-z0-9_-]{20,}",
  "npm_[A-Za-z0-9]{30,}",
  "(AKIA|ASIA)[0-9A-Z]{16}",
  "AIza[0-9A-Za-z_-]{35}",
  "xox[abprs]-[A-Za-z0-9-]{10,}",
  "[sr]k_(live|test)_[A-Za-z0-9]{16,}",
  "eyJ[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}\\.[A-Za-z0-9_-]{8,}",
  "https://hooks\\.slack\\.com/services/[A-Za-z0-9/_-]+"
];

def _count($re): [scan($re)] | length;

# Redact one string, given the precomputed .env values.
def redact_with($vals):
  if type != "string" then .
  else
    reduce $vals[] as $v (.; split($v) | join("[REDACTED]"))
    | reduce _token_patterns[] as $p (.; gsub($p; "[REDACTED]"))
    # credentials inside URLs: the user and password before the @ in a URL
    | gsub("(?<s>[A-Za-z][A-Za-z0-9+.-]*://)[^/\\s:@]+:[^/\\s@]+@"; "\(.s)[REDACTED]@")
    # Authorization header values
    | gsub("(?<k>\\b(?:[Bb]earer|[Bb]asic|[Tt]oken))\\s+[A-Za-z0-9._~+/=-]{16,}"; "\(.k) [REDACTED]")
    # command line flags: --password x, --token=x
    | gsub("(?<k>--?(?:password|passwd|token|api-key|apikey|secret|auth-token)(?:=|\\s+))(?:\"[^\"]*\"|'[^']*'|[^\\s\"']+)"; "\(.k)[REDACTED]"; "i")
    # ENV_STYLE_SECRET=value or ENV_STYLE_SECRET: value
    | gsub("(?<k>\\b[A-Z0-9_]*(?:SECRET|TOKEN|PASSWORD|PASSWD|API_?KEY|ACCESS_?KEY|PRIVATE_?KEY|AUTH_?KEY|CREDENTIALS?)[A-Z0-9_]*\\s*[:=]\\s*)(?:\"[^\"]*\"|'[^']*'|[^\\s\"',;]{4,})"; "\(.k)[REDACTED]")
    # any-case secret_name=value (needs '=' so plain prose isn't touched)
    | gsub("(?<k>\\b[A-Za-z0-9_]*(?:secret|token|password|passwd|api_?key|access_?key|private_?key)[A-Za-z0-9_]*\\s*=\\s*)(?:\"[^\"]*\"|'[^']*'|[^\\s\"',;]{4,})"; "\(.k)[REDACTED]"; "i")
    # long random-looking strings: 32+ chars mixing upper, lower and digits
    | gsub("(?<t>[A-Za-z0-9+=_-]{32,})";
        if (.t | _count("[0-9]") >= 3 and _count("[A-Z]") >= 2 and _count("[a-z]") >= 2)
        then "[REDACTED]" else .t end)
  end;

def redact($envtext): redact_with(env_secrets($envtext));

# Redact every string in a JSON document.
def redact_all($envtext):
  env_secrets($envtext) as $vals
  | walk(if type == "string" then redact_with($vals) else . end);
