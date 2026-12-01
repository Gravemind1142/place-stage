--!strict
-- What commands need from the outside world, so tests can fake it.

local openCloud = require("./openCloud")
local luauExecution = require("./luauExecution")

export type Context = {
	client: openCloud.Client,
	clock: luauExecution.Clock,
	log: (message: string) -> (), -- progress, to stderr
	readFile: (path: string) -> string?, -- nil if missing
	writeFile: (path: string, contents: string) -> (),
	getEnv: (name: string) -> string?, -- an environment variable, nil if unset
}

return nil
