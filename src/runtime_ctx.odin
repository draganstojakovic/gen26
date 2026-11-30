package main

import "base:runtime"

runtime_ctx :: #force_inline proc "contextless" () -> runtime.Context {
	return runtime.default_context()
}
