#!/bin/sh
# End-to-end tests in a fresh LazyVim that has nothing but the documented install snippet.
# Neovim's folders are kept in .tests/, so only the first run downloads things.
cd "$(dirname "$0")/.." || exit 1
plugin=$PWD
work=$plugin/.tests
export XDG_CONFIG_HOME="$work/config" XDG_DATA_HOME="$work/data" XDG_STATE_HOME="$work/state" XDG_CACHE_HOME="$work/cache"

if [ ! -d "$work/config/nvim" ]; then
  git clone -q --depth 1 https://github.com/LazyVim/starter "$work/config/nvim" || exit 1
  echo "return { \"javaide.nvim\", dir = \"$plugin\", opts = {} }" > "$work/config/nvim/lua/plugins/javaide.lua"
  nvim --headless +qa > "$work/install.log" 2>&1
fi
nvim --headless -c "luafile tests/install.lua" || exit 1

# The tests edit the projects, so they work on copies
copies=$(mktemp -d)
cp -R tests/fixtures/maven tests/fixtures/gradle tests/fixtures/gradle-kts "$copies"
cp -R tests/fixtures/gradle/src "$copies/gradle-kts" # the same project with Kotlin build scripts
echo "*" > "$copies/.ignore" # projects are found in a folder that Git or rg ignores, too
echo "Projects and logs: $copies"

# Each has its own cache: Neovim's cache of compiled Lua is not made for several first starts at once
run() {
  cd "$copies/$1" && PROJECT=$1 XDG_CACHE_HOME="$work/cache-$1" nvim --headless \
    -c "lua local ok, err = pcall(dofile, '$plugin/tests/e2e.lua') if not ok then io.write(err) vim.cmd('cq') end" \
    > "$copies/$1.log" 2>&1
}
run maven & maven=$!
run gradle & gradle=$!
run gradle-kts & kts=$!
status=0
wait $maven || status=1
wait $gradle || status=1
wait $kts || status=1
cat "$copies/maven.log" "$copies/gradle.log" "$copies/gradle-kts.log"
exit $status
