import fog3d from './fog3d.js';
import gltfTextured from './gltf-textured.js';
import msaa from './msaa.js';
import floatRT from './float-rt.js';
import layeredRT from './layered-rt.js';
import compressedTex from './compressed-tex.js';
import instancing from './instancing.js';
import shadowMap from './shadow-map.js';
import srgbLinear from './srgb-linear.js';
import hudComposite from './hud-composite.js';
import glChurn from './gl-churn.js';
import shaderMaterial from './shader-material.js';
import uniformArrays from './uniform-arrays.js';
import uintShift from './uint-shift.js';
import uintShiftPerf from './uint-shift-perf.js';

export const scenes = {
  fog3d,
  'gltf-textured': gltfTextured,
  msaa,
  'float-rt': floatRT,
  'layered-rt': layeredRT,
  'compressed-tex': compressedTex,
  instancing,
  'shadow-map': shadowMap,
  'srgb-linear': srgbLinear,
  'hud-composite': hudComposite,
  'gl-churn': glChurn,
  'shader-material': shaderMaterial,
  'uniform-arrays': uniformArrays,
  'uint-shift': uintShift,
  'uint-shift-perf': uintShiftPerf,
};
