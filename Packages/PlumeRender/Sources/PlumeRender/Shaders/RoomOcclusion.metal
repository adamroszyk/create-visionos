// Copyright 2026 100visionapps.
// Licensed under the Apache License, Version 2.0. See LICENSE.
//
// Real occlusion over passthrough (RoomOcclusionPass.swift, ADR 0014): the room mesh ARKit's scene reconstruction
// finds is drawn depth-only before anything else in the scene pass, so paint behind a real sofa or wall fails the
// depth test and leaves alpha 0 there (passthrough shows). Each vertex is pushed `params.x` metres away from the eye
// so paint lying on a real surface is not swallowed by a mesh that sits a little proud of it.
//
// Bindings:
//   PLBindVertices  packed_float3 mesh-local positions
//   PLBindMaterial  RoomOcclusionUniforms (vertex)
//   PLBindView      PLViewUniforms[2] (clipFromWorld)
//   PLBindDraw      PLDrawParams (eyeBase for dedicated passes)

#include <metal_stdlib>
#include "../../PlumeShaderTypes/include/PlumeShaderTypes.h"
using namespace metal;

#ifndef PL_FC_AMPLIFIED_DECLARED
#define PL_FC_AMPLIFIED_DECLARED
constant bool FC_AMPLIFIED [[function_constant(PLFCAmplified)]];
#endif

// Mirrored in Swift (RoomOcclusionPass.Uniforms).
struct RoomOcclusionUniforms {
  float4x4 worldFromMesh;
  float4 eyeWorld[2];
  float4 params;   // x push-back (metres)
};

vertex float4 vs_room_occluder(uint vid [[vertex_id]],
                               uint amp [[amplification_id, function_constant(FC_AMPLIFIED)]],
                               const device packed_float3* positions [[buffer(PLBindVertices)]],
                               constant RoomOcclusionUniforms& u [[buffer(PLBindMaterial)]],
                               constant PLViewUniforms* views [[buffer(PLBindView)]],
                               constant PLDrawParams& dp [[buffer(PLBindDraw)]])
{
  const uint eye = FC_AMPLIFIED ? amp : dp.eyeBase;
  float3 w = (u.worldFromMesh * float4(float3(positions[vid]), 1.0)).xyz;
  const float3 toVertex = w - u.eyeWorld[min(eye, 1u)].xyz;
  const float len = length(toVertex);
  if (len > 1e-4) { w += toVertex / len * u.params.x; }
  return views[eye].clipFromWorld * float4(w, 1.0);
}
