-- Runs every test file. Usage, from the repo root: lua tests/run.lua
package.path = "tests/?.lua;" .. package.path
local T = require("harness")
local out = io.stdout
for _, name in ipairs({ "price_test", "flow_test", "ui_test", "perf_test" }) do
  local before = T.failures
  local chunk = assert(loadfile("tests/" .. name .. ".lua"))
  local ok, err = pcall(chunk, T)
  if not ok then T.failures = T.failures + 1; out:write("FAIL: ", name, " crashed: ", tostring(err), "\n") end
  out:write(("%-11s %s\n"):format(name, T.failures == before and "ok" or "FAILED"))
end
out:write(("%d checks, %d failed\n"):format(T.checks, T.failures))
os.exit(T.failures == 0 and 0 or 1)
