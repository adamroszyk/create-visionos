// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Reference images on the render session's side: the specs go to the engine (drawn) and to the grab (held by hand).
// The session keeps the last list so an engine created later (the space reopened) gets it too.

import PlumeRender

extension RenderSession {
  func setReferenceImages(_ specs: [ReferenceImageSpec]) {
    referenceImageSpecs = specs
    // Post first: the grab keeps drawing a pose it reported until the engine has drained this list.
    engine?.inbox.post(.setReferenceImages(specs))
    referenceGrab.setImages(specs)
  }
}
