#!/usr/bin/env bash
# Smoke test: installs WordPress, activates the theme, loads the front end and
# the admin screens the theme touches over HTTP, and fails on PHP errors,
# unexpected status codes or broken theme markup.
#
# Needs php (with mysqli), wp-cli and curl, and a MySQL database it may wipe.
# CI runs it from .github/workflows/checks.yml.  To run it locally against a
# throwaway MySQL in Docker:
#
#   docker run -d --name el-mysql -e MYSQL_ROOT_PASSWORD=root \
#     -e MYSQL_DATABASE=wordpress -p 3306:3306 mysql:8.0
#   DB_HOST=127.0.0.1:3306 tests/smoke-test.sh
#
# Settings (environment):
#   WP_VERSION  WordPress version to install (default: latest)
#   DB_HOST, DB_NAME, DB_USER, DB_PASS  (default: 127.0.0.1:3306, wordpress, root, root)
#   PORT        port for PHP's built-in server (default: 8089)
#   THEME_DIR   theme to test (default: the repo this script is in)
#
# Exit: 0 all clear, 1 a check failed, 2 setup failed.

set -uo pipefail

WP_VERSION="${WP_VERSION:-latest}"
DB_HOST="${DB_HOST:-127.0.0.1:3306}"
DB_NAME="${DB_NAME:-wordpress}"
DB_USER="${DB_USER:-root}"
DB_PASS="${DB_PASS-root}"
PORT="${PORT:-8089}"
THEME_DIR="${THEME_DIR:-$(cd "$(dirname "$0")/.." && pwd -P)}"

# wp-cli needs more than PHP's default 128M to unpack WordPress, and its own
# PHP notices belong in wp.log rather than in the output.
WP_CLI="$(command -v wp)" || { echo "smoke-test: wp-cli isn't installed" >&2; exit 2; }

URL="http://127.0.0.1:$PORT"
WORK="$(mktemp -d)"
WP_DIR="$WORK/wordpress"
LOG="$WORK/debug.log"
PAGES="$WORK/pages"
mkdir -p "$PAGES"

server_pid=""
cleanup() {
    [ -n "$server_pid" ] && kill "$server_pid" 2>/dev/null
    rm -rf "$WORK"
}
trap cleanup EXIT

setup_fail() {
    echo "smoke-test: $1" >&2
    [ -s "$WORK/wp.log" ] && tail -20 "$WORK/wp.log" >&2
    exit 2
}

wp_cli() { php -d memory_limit=1G -d display_errors=stderr "$WP_CLI" --path="$WP_DIR" "$@" 2>>"$WORK/wp.log"; }
wp() { wp_cli --skip-plugins --skip-themes "$@"; }
wp_theme() { wp_cli "$@"; }

failures=0
fail() {
    echo "  FAIL: $1"
    failures=$((failures + 1))
}

echo "PHP $(php -r 'echo PHP_VERSION;'), WordPress $WP_VERSION, theme from $THEME_DIR"

# --- WordPress -------------------------------------------------------------

wp core download --version="$WP_VERSION" --quiet || setup_fail "couldn't download WordPress $WP_VERSION"
wp config create --dbname="$DB_NAME" --dbuser="$DB_USER" --dbpass="$DB_PASS" --dbhost="$DB_HOST" --skip-check --quiet \
    || setup_fail "couldn't write wp-config.php"
wp config set WP_DEBUG true --raw --quiet
wp config set WP_DEBUG_DISPLAY false --raw --quiet
wp config set WP_DEBUG_LOG "$LOG" --quiet
wp config set SCRIPT_DEBUG true --raw --quiet
wp config set DISABLE_WP_CRON true --raw --quiet
# A fresh database each run.  Done with mysqli rather than `wp db reset`, which
# needs the mysql client installed.
php -r '
    mysqli_report( MYSQLI_REPORT_ERROR | MYSQLI_REPORT_STRICT );
    list( $host, $port ) = array_pad( explode( ":", $argv[1] ), 2, 3306 );
    $db = new mysqli( $host, $argv[2], $argv[3], "", (int) $port );
    $name = $db->real_escape_string( $argv[4] );
    $db->query( "DROP DATABASE IF EXISTS `$name`" );
    $db->query( "CREATE DATABASE `$name`" );
' "$DB_HOST" "$DB_USER" "$DB_PASS" "$DB_NAME" 2>>"$WORK/wp.log" \
    || setup_fail "couldn't reset database $DB_NAME on $DB_HOST"
wp core install --url="$URL" --title="Smoke Test" --admin_user=admin --admin_password=password \
    --admin_email=admin@example.com --skip-email --quiet || setup_fail "couldn't install WordPress"
installed="$(wp core version)"
echo "Installed WordPress $installed."

# The theme, without the development files the release zip leaves out.
mkdir -p "$WP_DIR/wp-content/themes/el-theme"
(cd "$THEME_DIR" && tar -c --exclude=./vendor --exclude=./.git --exclude=./node_modules .) \
    | tar -x -C "$WP_DIR/wp-content/themes/el-theme" || setup_fail "couldn't copy the theme"
wp_theme theme activate el-theme --quiet || setup_fail "couldn't activate the theme"

# --- Content ---------------------------------------------------------------

post_id="$(wp post create --post_title='Smoke test post' --post_content='<!-- wp:paragraph --><p>Smoke test post body.</p><!-- /wp:paragraph --><!--nextpage--><p>Second page.</p>' --post_status=publish --porcelain)" \
    || setup_fail "couldn't create a post"
page_id="$(wp post create --post_type=page --post_title='Smoke test page' --post_content='<p>Smoke test page body.</p>' --post_status=publish --porcelain)" \
    || setup_fail "couldn't create a page"
menu_id="$(wp menu create 'Primary' --porcelain)" || setup_fail "couldn't create a menu"
wp menu item add-post "$menu_id" "$page_id" --quiet
wp_theme menu location assign "$menu_id" primary --quiet || setup_fail "couldn't assign the primary menu"
wp option update el_theme_site_code --format=json \
    '{"head":"<meta name=\"el-smoke\" content=\"head\">","body":"<div id=\"el-smoke-body\"></div>","footer":"<div id=\"el-smoke-footer\"></div>"}' \
    --quiet || setup_fail "couldn't save test site code"

# Logged-in admin cookies, for the admin screens.
cookies="$(wp_theme eval '
    $exp = time() + HOUR_IN_SECONDS;
    echo AUTH_COOKIE . "=" . wp_generate_auth_cookie( 1, $exp, "auth" ) . "; "
        . LOGGED_IN_COOKIE . "=" . wp_generate_auth_cookie( 1, $exp, "logged_in" );
')" || setup_fail "couldn't create a login cookie"

# Only what the HTTP requests below log counts.
: > "$LOG"

# --- Server ----------------------------------------------------------------

(cd "$WP_DIR" && exec php -S "127.0.0.1:$PORT" -t "$WP_DIR") >"$WORK/server.log" 2>&1 &
server_pid=$!
disown "$server_pid" 2>/dev/null
for _ in $(seq 1 50); do
    curl -s -o /dev/null "$URL/wp-login.php" && break
    sleep 0.2
done
curl -s -o /dev/null "$URL/wp-login.php" || setup_fail "PHP's built-in server didn't start on port $PORT"

# fetch NAME PATH STATUS [cookie]: saves the page to $PAGES/NAME.html and
# checks the status code and that no PHP error made it into the page.
fetch() {
    local name="$1" path="$2" want="$3" cookie="${4:-}" got file="$PAGES/$1.html"
    echo "$name: $path"
    got="$(curl -s -o "$file" -w '%{http_code}' ${cookie:+-b "$cookie"} "$URL$path")"
    [ "$got" = "$want" ] || fail "status $got, expected $want"
    if grep -qE '(Fatal error|Parse error|Warning|Notice|Deprecated)</b>:|There has been a critical error' "$file"; then
        fail "PHP error in the page"
    fi
}

# front_page NAME: checks the theme's markup on a front-end page.
front_page() {
    local file="$PAGES/$1.html" h1s
    h1s="$(grep -o '<h1[ >]' "$file" | wc -l | tr -d ' ')"
    [ "$h1s" = 1 ] || fail "$h1s <h1> elements, expected exactly 1"
    grep -q 'href="#content"' "$file" || fail "no skip link"
    grep -q '<main id="content"' "$file" || fail "no <main id=\"content\">"
    grep -q 'el-theme/style.css' "$file" || fail "theme stylesheet not enqueued"
    grep -q 'class="el-default-header' "$file" || fail "no default header"
    grep -q 'class="el-default-footer' "$file" || fail "no default footer"
    grep -q 'class="el-menu' "$file" || fail "primary menu not printed"

    # Site code: head inside <head>, body straight after <body>, footer last.
    local problem
    while IFS= read -r problem; do
        [ -n "$problem" ] && fail "$problem"
    done < <(php -r '
        $html = file_get_contents( $argv[1] );
        $pos = function ( $needle ) use ( $html ) { return strpos( $html, $needle ); };
        $head = $pos( "<meta name=\"el-smoke\" content=\"head\">" );
        $body = $pos( "<div id=\"el-smoke-body\"></div>" );
        $foot = $pos( "<div id=\"el-smoke-footer\"></div>" );
        $problems = array();
        if ( false === $head || $head > $pos( "</head>" ) ) { $problems[] = "head code not inside <head>"; }
        if ( false === $body || false === $pos( "<body" ) || $body < $pos( "<body" ) || $body > $pos( "skip-link" ) ) { $problems[] = "body code not right after <body>"; }
        if ( false === $foot || $foot > $pos( "</body>" ) || $foot < $pos( "el-default-footer" ) ) { $problems[] = "footer code not at the end of <body>"; }
        foreach ( $problems as $problem ) { echo $problem, "\n"; }
    ' "$file")
    return 0
}

# --- Front end -------------------------------------------------------------

fetch home "/" 200 && front_page home
fetch post "/?p=$post_id" 200 && front_page post
fetch post-page-2 "/?p=$post_id&page=2" 200 && front_page post-page-2
grep -q 'class="page-links"' "$PAGES/post.html" || fail "post: no page links for a paged post"
fetch page "/?page_id=$page_id" 200 && front_page page
fetch category "/?cat=1" 200 && front_page category
fetch author "/?author=1" 200 && front_page author
fetch search "/?s=smoke" 200 && front_page search
fetch search-empty "/?s=nothing-matches-this" 200 && front_page search-empty
fetch not-found "/?p=99999999" 404 && front_page not-found
fetch feed "/?feed=rss2" 200
fetch logged-in-home "/" 200 "$cookies" && front_page logged-in-home

# A static front page, with the blog on its own page.
blog_id="$(wp post create --post_type=page --post_title='Blog' --post_status=publish --porcelain)"
wp option update show_on_front page --quiet
wp option update page_on_front "$page_id" --quiet
wp option update page_for_posts "$blog_id" --quiet
fetch static-front "/" 200 && front_page static-front
fetch blog-page "/?page_id=$blog_id" 200 && front_page blog-page

# --- Admin -----------------------------------------------------------------

fetch dashboard "/wp-admin/" 200 "$cookies"
grep -q 'id="wpadminbar"' "$PAGES/dashboard.html" || fail "dashboard: not logged in"
fetch themes "/wp-admin/themes.php" 200 "$cookies"
fetch site-code "/wp-admin/themes.php?page=el-theme-site-code" 200 "$cookies"
for location in head body footer; do
    grep -q "name=\"el_theme_site_code\[$location\]\"" "$PAGES/site-code.html" || fail "site-code: no $location field"
done
grep -q 'el-smoke-body' "$PAGES/site-code.html" || fail "site-code: saved code not shown"
fetch customizer "/wp-admin/customize.php" 200 "$cookies"
fetch edit-post "/wp-admin/post.php?post=$post_id&action=edit" 200 "$cookies"
fetch edit-page "/wp-admin/post.php?post=$page_id&action=edit" 200 "$cookies"

# --- PHP log ---------------------------------------------------------------

# Everything the theme logs counts, and so does anything that isn't a
# deprecation: notices like "called incorrectly" point at core files even when
# the theme caused them.  Deprecations from core and wp-cli are left out,
# since older WordPress on newer PHP logs plenty of them.
#
# Known core bugs the theme can't do anything about, as regular expressions:
known_core=(
    # Older WordPress opens the Customizer's widget templates even when the
    # theme registers no widget areas, and reads the missing panel's title.
    # PHP 8 calls it a warning, PHP 7.4 a notice.
    "(Attempt to read property \"title\" on null|Trying to get property 'title' of non-object) in .*/wordpress/wp-includes/class-wp-customize-widgets\\.php"
)
echo "PHP error log:"
if [ -s "$LOG" ]; then
    problems="$(grep -E '^\[' "$LOG" | grep -E '/themes/el-theme/|PHP (Fatal|Parse|Warning|Notice|Recoverable)|PHP Exception' || true)"
    for known in "${known_core[@]}"; do
        problems="$(printf '%s\n' "$problems" | grep -vE "$known" || true)"
    done
    ignored="$(grep -cE 'PHP Deprecated' "$LOG" || true)"
    if [ -n "$problems" ]; then
        fail "the theme or WordPress logged errors:"
        printf '%s\n' "$problems" | sed 's/^/    /' | head -40
    else
        echo "  clean ($ignored deprecation notices from outside the theme ignored)"
    fi
else
    echo "  clean"
fi

echo
if [ "$failures" -eq 0 ]; then
    echo "All smoke checks passed."
    exit 0
fi
echo "$failures smoke check(s) failed."
exit 1
