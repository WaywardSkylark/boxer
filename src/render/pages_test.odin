// SPDX-License-Identifier: GPL-2.0-or-later
package render

import "core:testing"

@(test)
finish_page_limits :: proc(t:^testing.T) {
	r:=new(Renderer)
	defer free(r)
	limits:=&r.properties.limits
	limits.maxBoundDescriptorSets,limits.maxVertexInputBindings=4,3
	testing.expect(t,!supports_finish_page(r))
	limits.maxBoundDescriptorSets,limits.maxVertexInputBindings=5,2
	testing.expect(t,!supports_finish_page(r))
	limits.maxVertexInputBindings=3
	testing.expect(t,supports_finish_page(r))
}
