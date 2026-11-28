-- Spike 6: parse the spec's promote.toml with Lute's TOML battery, and reject a bad one.
local toml = require("@batteries/toml")
local fs = require("@std/fs")
local json = require("@std/json")
local cfg = toml.deserialize(fs.readFileToString("build/promote.toml"))
print(json.serialize(cfg))
print("from.place", cfg.from.place, "patch.inputs.data", cfg.patch.inputs.data, "artifacts", cfg.artifacts["snapshot-result"])
local ok, err = pcall(toml.deserialize, "[from]\nplace = \n")
print("bad toml rejected:", not ok, tostring(err):sub(1, 200))
