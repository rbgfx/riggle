# Changelog

## [Unreleased]

- Load 3MF files, the format of programs for 3D printers, with their parts, colors, textures, and units.
- Write any model in its current pose with its colors as a 3MF file with `Scene#write_3mf` or `riggle convert model.glb model.3mf`.
- Keep the look of colors when a model changes its format. glTF files hold linear colors, unlike the other formats, so a PLY scan or an OBJ model got too bright as a GLB file, and a glTF model too dark as a PLY or OBJ file.

## [0.10.0] - 2026-12-30

- Print errors of the command also with `RUBYOPT=-W0`, which turns warnings off.
- Write fewer vertices for flat parts in `Scene#simplify` and `riggle convert --triangles`.
- Simplify models in about 20% less time.
- Read and write models inside of a `Ractor`.
- Draw a model from the front, from above, from the right, and at an angle in one picture with `riggle render --views`.
- Catch `Riggle::UnsupportedError` with `rescue Riggle::Error` too. It is still a kind of `ArgumentError`.
- Explain points in one flat list in `Riggle.mesh`.
- Turn a model in `riggle view` with 20 to 30% less computing time for each picture. Its normals and vertices are prepared only once.
- Share the weights of a skin also when they are whole numbers. Vertices with weights such as 1 and 3 moved to the origin.
- Draw and shade primitives without indices, which raised a `NoMethodError`.
- Smear the picture less where a cut in the texture ends, in `Scene#simplify` and `riggle convert --triangles`.

## [0.9.0] - 2026-12-28

- Leave out the triangles that a shape needs least with `riggle convert scan.ply small.glb --triangles 5000` and `Scene#simplify`. Outlines, textures, colors, and materials stay in place, and closed shapes stay closed.
- Print the version with `riggle -v` too, as the other commands of rbgfx do.
- Explain wrong colors, texture coordinates, and materials in `Riggle.mesh`.
- Take the names of colors, such as `white`, in `--background` and `--edges`.
- Read colors of MTL files with a single number, such as `Kd 0.5`, as gray, and `d -halo 0.8` as an opacity.
- Explain wrong colors of glTF materials, and name damaged images.
- Read and write the normal maps of glTF and OBJ materials as `normal_texture` and `normal_scale`. Converting a model lost them.
- Draw large models in about 20% less time in `riggle render`, and convert them for RBGL with less memory.
- Explain OBJ and glTF files with vertices that are not finite, as for STL and PLY files.
- Show the triangles of a model with `--edges "#000000"` in `riggle render` and `riggle view`. It needs rbgl 1.5.0 or newer.
- Turn a glTF model upright for 3D printers with `riggle convert robot.glb robot.stl --up z`. Models lay on their back there.
- Show in `riggle info` whether a model is a solid without holes, and its volume. `Scene#open_edges` and `Scene#volume` return the numbers.
- Look at a model from all sides with `riggle view model.glb`, which opens a window that the mouse and the arrow keys control, and play an animation with `--clip`. With `--terminal`, the model appears in the terminal.
- Build a model from your own points and faces with `Riggle.mesh`, for example to write a computed surface as an STL or GLB file.
- Name the valid values for an unknown `normals:` in `Riggle.load`, which ignored it.
- Write a PNG to the standard output with `riggle render MODEL -`, for example for `| termvas view -`, which shows it in the terminal.
- Say that a file is not a model in `Riggle.load` and the command, for example for an image. The message was about JSON.
- Read `.gltf` files that start with a byte order mark, as some editors on Windows write them.
- Add RBS signatures, which were empty.

## [0.8.0] - 2026-12-26

- Add the `riggle` command. `riggle info model.glb` shows what is in a model, and `riggle convert model.glb model.stl` writes GLB, OBJ, STL, and PLY files, in the pose of an animation with `--clip` and `--time`, and in another unit with `--scale`.
- Draw a picture of a model with `riggle render model.glb model.png`, from any side and in the pose of an animation. It needs rbgl 1.2.0 or newer, but no window.
- Write any model in its current pose as an OBJ file with its materials and textures, with `Scene#write_obj` and `riggle convert model.glb model.obj`.
- Read the metal, the roughness, and the glow texture (`Pm`, `Pr`, and `map_Ke`) of MTL files.
- Replace bytes that are not UTF-8 in glTF files. In the path of an animation, they raised an `EncodingError`, and in names they left strings that Ruby cannot process.
- Name the valid values when an option has an unknown one.
- End without a list of running methods when Ctrl-C stops the command.

## [0.7.0] - 2026-12-26

- Write any model in its current pose with its materials and textures as a GLB file with `Scene#write_glb`, for example to show an OBJ model or a scan on a web page.
- Load glTF files faster by decoding only the images that `Material` holds, not normal and occlusion maps. DamagedHelmet from the Khronos samples takes about 8 seconds instead of 11.

## [0.6.0] - 2026-12-25

- Load glTF files with meshopt compression (`EXT_meshopt_compression` and `KHR_meshopt_compression`), as gltfpack writes them. They raised `UnsupportedError`.
- Read the lines (`l`) and points (`p`) of OBJ files as primitives with the mode `:lines` or `:points`, and OBJ files with nothing but vertices as points. They were left out, so such a model was empty.

## [0.5.0] - 2026-12-25

- Read the lights of glTF files (`KHR_lights_punctual`) with `scene.lights`. Files that require this extension did not load.
- Hide a node and everything below it with `node.hidden = true`. Nodes that a glTF file hides (`KHR_node_visibility`) are hidden too. Files that require this extension did not load.
- Load glTF files that require an unknown material extension, such as `KHR_materials_clearcoat`, with a warning. They raised `UnsupportedError`.
- Read OBJ files that number texture coordinates or normals without holding any, OBJ files in UTF-16, and PLY files with mixed line endings in the header. They raised an error.
- Speed up `world_primitives` and `bounds` for scenes with many skins. A sample with 84 skins and 924 nodes takes about 0.02 seconds in place of 0.75.
- Describe scenes, primitives, and animation channels in one line at a prompt, without all of their vertices and keys.

## [0.4.0] - 2026-12-25

- Write any model in its current pose as an STL file with `Scene#write_stl`, or with its colors as a PLY file with `Scene#write_ply`.
- Speed up everything that handles many vertices. glTF files load in about 40% less time, and poses, skinning, and normals take about a quarter less.
- Raise `ArgumentError` with the reason for broken glTF files. Broken JSON, missing properties, and values of a wrong type raised `JSON::ParserError`, `KeyError`, or `NoMethodError`.
- Refuse glTF accessors that have no data but claim more than 10 million elements, which filled the memory.
- Load without warnings when Ruby runs with `-w`, as `rake test` does.

## [0.3.0] - 2026-12-25

- Read `unlit`, `double_sided`, and `alpha_cutoff` of glTF materials. Files that require `KHR_materials_unlit` failed to load.
- Read the vertex colors of OBJ files that have six numbers per vertex into `Primitive#colors`.
- Name the extension when a glTF file holds its geometry only with Draco or meshopt compression but does not list the extension as required. Draco meshes loaded with every vertex at the origin.
- Generate smooth normals faster. Loading a large glTF file without normals takes less than half the time, and an OBJ file about 30% less.
- Read `transmission` and `ior` of glTF materials, which describe glass. Files that require `KHR_materials_transmission` or `KHR_materials_ior` failed to load.
- Read the diffuse color, its texture, and the glossiness of glTF materials that have only `KHR_materials_pbrSpecularGlossiness`. Such models were white, or failed to load when the file requires the extension.
- Load STL and PLY files, as text and binary. A file with 500,000 triangles takes about half a second in binary, and two to three seconds as text.

## [0.2.0] - 2026-12-24

Textured OBJ models are no longer upside down. If your code flips the `v` texture coordinate of OBJ files, for example with `1 - v`, remove that when you upgrade.

- Fix world matrices of nodes whose contents equal those of an earlier node.
- Use linear blend skinning for mirrored joints, which dual quaternions cannot represent.
- Loop every animation channel over the animation duration, so shorter channels stay in sync.
- Generate one normal per face with `normals: :flat`, which previously averaged them.
- Smooth generated OBJ normals across UV, normal, and material seams, including with `normals: :force_smooth`.
- Read OBJ and MTL files that contain Latin-1 bytes or a byte order mark.
- Keep MTL opacity set before `Kd`, read `Tr`, `Ke`, and several `mtllib` files, and skip `map_Kd` options.
- Load glTF buffers and images with percent-encoded URIs or below a symlinked directory.
- Load glTF files with missing images when `load_images: false`, and textures without a source.
- Reject glTF primitives with out-of-range indices or mismatched attributes with clear errors.
- Read all glTF `JOINTS_n` and `WEIGHTS_n` sets instead of only the first four influences.
- Add morph targets: `Primitive#targets`, `Primitive#morph`, node weights, and `weights` animation channels, which previously failed when sampled.
- Ignore glTF animation channels without a target node and reject samplers whose input and output counts differ.
- Add `Scene#world_matrices`, and treat omitted node translations, rotations, and scales as identity.
- Speed up linear blend and dual quaternion skinning without changing the results.
- Load glTF accessors and OBJ faces faster.
- Load OBJ files about 20% faster.
- Load glTF triangle strips and fans, and files that require `KHR_mesh_quantization`, which previously failed.
- Accept `normals: :smooth`, `:force_smooth`, and `:flat` for glTF files, as for OBJ files.
- Add `Scene#each_mesh` to visit the placed meshes of the default glTF scene, and `Scene#scenes` and `Scene#default_scene` to pick another one.
- Load glTF points and lines, which previously failed. `Primitive#mode` tells them apart from triangles.
- Count the `v` texture coordinate of OBJ files from the top of the image, as glTF, RBGL, and Caustics do. Textured OBJ models rendered upside down. Remove any `1 - v` that your code applies to them.
- Speed up `Mat4#transform`.
- Add `Scene#bounds` and `Primitive#bounds`, for placing a camera around a model.
- Load glTF files whose images Tessel cannot decode, such as JPEG. Loading stopped with `Tessel::UnsupportedError`. A warning now names the images, and their textures have no `image`.
- Support `KHR_texture_transform`, and read the glTF UV set that the base color texture names. `Primitive#uvs` always came from `TEXCOORD_0`, and files that require the extension failed to load.
- Add `Scene#world_primitives`, which returns the primitives of the posed scene in world space, and reverses the faces of mirrored nodes.
- Read `metallic`, `roughness`, `metallic_roughness_texture`, and `emissive_texture` of glTF materials, and multiply `emissive` by `KHR_materials_emissive_strength`. Files that require the extension failed to load.
- Add `Scene#cameras`, which returns the glTF cameras in world space.
- Add `Scene#blend_poses` to fade between animations, and `Scene#reset_pose!` to return to the loaded pose.

## [0.1.2] - 2026-09-26

- Correct blended dual quaternion transforms during skinning.
- Reject invalid glTF node, skin, accessor, and buffer references with clear errors.

## [0.1.1] - 2026-09-25

## [0.1.0] - 2026-09-23

- Initial release.
