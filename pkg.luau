return {
	package = {
		name = "place-promote",
		version = "0.0.0",
		dependencies = {
			-- Lute's batteries (toml for promote configs), pinned to the same tag as foreman.toml's lute.
			batteries = {
				sourceKind = "github",
				name = "batteries",
				source = "https://github.com/luau-lang/lute",
				rev = "v1.0.1-nightly.20261120",
				target = "batteries",
			},
		},
	},
}
