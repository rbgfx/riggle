<h1 align="center">Riggle</h1>

<p align="center">OBJ, glTF, STL, PLY, and 3MF loading with CPU skinning for Ruby graphics.</p>

<p align="center">
  <a href="https://rubygems.org/gems/riggle"><img src="https://badge.fury.io/rb/riggle.svg" alt="Gem Version"></a>
  <a href="https://rubygems.org/gems/riggle"><img src="https://img.shields.io/gem/dt/riggle?label=downloads" alt="Downloads"></a>
  <a href="https://www.ruby-lang.org/"><img src="https://img.shields.io/badge/ruby-%3E%3D3.1-CC342D?logo=ruby&amp;logoColor=white" alt="Ruby Version"></a>
  <a href="LICENSE.txt"><img src="https://img.shields.io/badge/license-MIT-750014.svg" alt="License"></a>
</p>

[Features](#features) · [Installation](#installation) · [Quick Start](#quick-start)

***

Riggle turns common 3D asset files into small Ruby scene objects: meshes, primitives, nodes, materials, animation channels, and skinning data.

## Features

- OBJ loading with fan triangulation and negative indices.
- glTF JSON and GLB loading, including data URI buffers and accessors.
- STL and PLY loading for 3D prints and scans, as text and binary.
- 3MF loading with colors, textures, parts, and units, as slicers and CAD programs write them.
- GLB, OBJ, STL, PLY, and 3MF export of any model in its current pose.
- Simplification of scans and other detailed models to a number of triangles.
- A command that shows what is in a model and converts it.
- Node transforms, materials, and multiple scenes.
- Animation clips that can be blended.
- Linear blend skinning (LBS) and dual quaternion skinning (DQS).
- Morph targets with animated weights.
- Bounding boxes of posed scenes and primitives.
- glTF cameras and lights in world space.
- An optional RBGL adapter for vertex and index buffers.
- Defaults for missing normals, UVs, and colors when adapting to RBGL.

## Installation

Add Riggle to your Gemfile:

~~~ruby
gem "riggle"
~~~

Then run:

~~~sh
bundle install
~~~

Or install the released gem:

~~~sh
gem install riggle
~~~

### Requirements

- Ruby 3.1 or newer.
- RBGL is optional and only needed when using the RBGL adapter.
- [Tessel](https://github.com/rbgfx/tessel) is optional and only needed to decode glTF images. Pass `load_images: false` to load without it. For a small picture of a model, `preview: 640` loads only the textures of the base color and the glow, and large JPEG images at a fraction of their size. JPEG images need Tessel 0.5 or newer, and no version decodes WebP. Riggle prints a warning that names the images it cannot decode and loads the rest of the file.

## Quick Start

~~~ruby
require "riggle"

scene = Riggle.load("model.obj", normals: :smooth)
primitive = scene.meshes.first.primitives.first
puts primitive.positions.length
~~~

Look into a model or convert it without writing Ruby:

~~~sh
riggle info robot.glb
riggle convert robot.glb robot.stl --clip Wave --time 0.5 --scale 1000 --up z
riggle convert scan.ply scan.glb --triangles 5000
riggle render robot.glb robot.png --turn 45 --tilt 30
riggle view robot.glb --clip Wave
~~~

`riggle info` prints the shapes, the size, the materials, and the animations.
`--clip` and `--time` choose the pose of an animated model. glTF files measure in
meters and most programs for 3D printers in millimeters, which `--scale 1000`
converts. Their z axis points up, not the y axis, so `--up z` puts a glTF model on its feet
there, and `--up y` turns a model for printers back.

`riggle info` also shows the volume of a solid, or how many edges are open. Many programs for
3D printers need a surface without holes. `scene.volume` and `scene.open_edges` return the
same numbers.

`--triangles 5000` leaves out the triangles that the shape needs least, because scans often have
hundreds of thousands. Flat parts lose the most. Outlines, textures, colors, and materials stay in
place, and closed shapes stay closed. In Ruby, `scene.simplify(5000)` returns the smaller scene in
the current pose, without its animations.

`riggle render` draws a picture of the whole model with its colors and textures. It
needs Tessel and the [RBGL](https://github.com/rbgfx/rbgl) gem, version 1.2.0 or newer,
but no window. `--turn` goes around the model and `--tilt` above it, in degrees. `--size
1280x960` and `--background white` or `"#223344"` change the picture. Without a background, PNG
files are transparent. Models for 3D printers often need `--up z`, the default for 3MF files. `--edges "#000000"`
draws lines around each triangle and needs RBGL 1.5.0 or newer. `--views` draws the model
four times at the same scale, as in a technical drawing: from the front, from above over it, from
the right beside it, and in the corner as `--turn` and `--tilt` say.
`riggle render robot.glb - | termvas view -` shows the picture in the terminal with
[Termvas](https://github.com/rbgfx/termvas).

`riggle view robot.glb` opens a window to look at the model from all sides. Drag the
mouse or press the arrow keys to turn it, scroll or press `+` and `-` to zoom, and press
`q` to quit. `--clip Wave` plays an animation. On macOS the window needs the
[Metaco](https://github.com/rbgfx/metaco) gem. `--terminal` shows the model in the
terminal instead, which also works over SSH and needs Termvas. A model with 10,000
triangles takes about 0.2 seconds for each picture while it turns.

Get every primitive of a model in world space. This works the same for every
format:

~~~ruby
Riggle.load("room.glb").world_primitives.each do |primitive|
  puts "#{primitive.material&.name}: #{primitive.positions.length} vertices"
end
~~~

`world_primitives` applies node transforms, morph weights, and linear blend
skinning to the positions and normals. Use `each_mesh` to get the meshes in their
own coordinates and apply the matrices yourself, for example in a shader:

~~~ruby
Riggle.load("room.glb").each_mesh do |mesh, matrix, node|
  puts "#{mesh.name} at #{matrix.transform(Riggle::Vec3.new(x: 0, y: 0, z: 0)).to_a}"
end
~~~

A glTF file can hold several scenes. Both methods visit the default one. Pass an
entry of `scene.scenes` to visit another, such as
`scene.world_primitives(scene.scenes.last)`. `each_mesh` yields the identity
matrix for a skinned mesh, because skinning already returns world positions.
`node` is `nil` for OBJ, STL, and PLY files.

`scene.bounds` is the axis-aligned box around those meshes in world space, with
the current pose and morph weights. It has `min`, `max`, `center`, and the
`radius` of the sphere around the box, so you can place a camera that sees the
whole model. `primitive.bounds` is the box of one primitive in its own
coordinates. Both are `nil` when there is nothing to draw:

~~~ruby
bounds = Riggle.load("room.glb").bounds
field_of_view = Math::PI / 4
distance = bounds.radius / Math.sin(field_of_view / 2)
target = bounds.center.to_a
~~~

`scene.cameras` holds the glTF cameras in world space, in the current pose, and is
empty when the file has none. Each has a `position`, a `target` one step ahead, and an
`up` direction. Larb accepts them directly:

~~~ruby
require "larb"

camera = Riggle.load("room.glb").cameras.first
view = Larb::Mat4.look_at(camera.position, camera.target, camera.up)
projection = Larb::Mat4.perspective(camera.fov, camera.aspect || 16.0 / 9, camera.near, camera.far || 1000)
~~~

`camera.type` is `:perspective` or `:orthographic`. `fov` is the vertical angle of a
perspective camera in radians. An orthographic camera has a `width` and a `height`
instead. `aspect` and `far` are `nil` when the file leaves them open.

`scene.lights` holds the lights in the same way. In Blender, turn on **Punctual Lights**
when you export. Each light has a `color` of three numbers, an `intensity`, and a `type`:

- `:directional` shines along its `direction` from far away, like the sun.
- `:point` shines from its `position` to all sides.
- `:spot` does both. Its light is full up to `inner_angle` from the direction and ends
  at `outer_angle`, both in radians.

~~~ruby
Riggle.load("room.glb").lights.each do |light|
  puts "#{light.name}: #{light.type} from #{light.position.to_a}, #{light.intensity}"
end
~~~

The intensity is in lux for `:directional` and in candela for the others, so divide it by
the square of the distance. `range` is the distance where the light ends, or `nil`.

Set `hidden` of a node to leave out its mesh, its light, and everything below it. Riggle
also sets it for the nodes that a glTF file hides with `KHR_node_visibility`:

~~~ruby
scene.nodes.find { |node| node.name == "Roof" }.hidden = true
scene.write_stl("open_house.stl")
~~~

`primitive.colors` holds the vertex colors, as `r`, `g`, `b`, and `a` from 0 to 1, or is
`nil`. Riggle reads `COLOR_0` of glTF files, the colors of PLY files, and the three
numbers after the position in OBJ files. Multiply them by the base color of the material.

glTF files with meshopt compression, for example from gltfpack, load like other files.
Riggle does not decode Draco compression. Loading such a file raises
`Riggle::UnsupportedError` with the name of the extension. Export the file again without
Draco. A file that requires a material extension that Riggle does not know,
such as a clear coat, loads with a warning and without that effect.

`primitive.mode` is `:triangles`, `:lines`, or `:points`, and says how to read
`primitive.indices`. glTF and OBJ files can mix them. STL files hold only `:triangles`,
and an OBJ or PLY file with nothing but vertices is one primitive of `:points`.
Texture coordinates start at the top left of the image for every format, as in
RBGL.

`normals: :smooth` generates normals only where the file has none. Use
`:force_smooth` to replace existing normals, or `:flat` for one normal per face.
`:flat` gives every face its own vertices.

STL and PLY files hold one mesh without a material:

~~~ruby
part = Riggle.load("part.stl", normals: :flat)
size = part.bounds.max - part.bounds.min
puts "#{size.to_a.join(" x ")}, #{part.meshes.first.primitives.first.indices.length / 3} triangles"

scan = Riggle.load("scan.ply", normals: :smooth).meshes.first.primitives.first
puts "#{scan.positions.length} #{scan.mode == :points ? "points" : "vertices"}, colors: #{!scan.colors.nil?}"
~~~

STL files repeat the corners of every triangle. Riggle returns equal corners as one
vertex and leaves `normals` as `nil` unless you ask for them, because the file has none
that the triangles do not give. From PLY files it reads the normals, the texture
coordinates (`s` and `t`, or `u` and `v`), and the colors of the vertices. A PLY file
without faces is a point cloud, whose `mode` is `:points`. Values that belong to a
face, such as its color, are ignored. Triangle strips raise `Riggle::UnsupportedError`.

Write the triangles of any model as an STL file, for example to print an OBJ or glTF
model. It keeps the coordinates, so turn the model in the slicer if its Y axis points up:

~~~ruby
Riggle.load("figure.glb").write_stl("figure.stl")
~~~

An STL file has no colors. `write_ply` also keeps the points of a scan, and the normals,
the texture coordinates, and the colors of the vertices. A vertex has the color of its
material when the material has one. Textures are left out, and so are lines:

~~~ruby
Riggle.load("figure.glb").write_ply("figure.ply")
~~~

3MF is the newer format of programs for 3D printers. Riggle reads the objects on the build
plate with their parts, colors, and textures, also from projects of Bambu Studio and
PrusaSlicer, whose colors for the printer it does not know. All lengths become
millimeters. Beam lattices and slices are ignored, and of several textures on top of each
other only the last one shows. Each object is a node:

~~~ruby
plate = Riggle.load("plate.3mf")
plate.nodes.each { |node| puts "#{node.name || "object"}: #{node.mesh ? "mesh" : "#{node.children.length} parts"}" }
puts "#{plate.volume.round} mm³"
~~~

`write_3mf` writes the triangles as one object with the colors of the materials and
vertices, and without textures. Corners at the same place become one vertex, so that
slicers see a closed shape. The numbers count as millimeters:

~~~ruby
Riggle.load("figure.glb").write_3mf("figure.3mf")
~~~

The colors of glTF files are linear, and those of all other files are colors of a screen.
All methods that write files convert them, so a model looks the same afterwards.
`scene.linear_colors` tells which of the two a loaded model has.

`write_glb` keeps the materials and textures too, in one file that browsers, Blender, and
game engines open. Use it to put an OBJ model or a scan on a web page, or to save one
moment of an animation:

~~~ruby
Riggle.load("chair.obj").write_glb("chair.glb")
~~~

The file holds one mesh without nodes, animations, cameras, or lights. Loaded images are
written as PNG. Load a glTF file with `load_images: false` to copy its PNG and JPEG files
as they are.

`write_obj` does the same for programs that only open OBJ files. It writes the materials to
`chair.mtl` and the textures to `chair_1.png` and so on in the same folder, over files that
have these names:

~~~ruby
Riggle.load("chair.glb").write_obj("chair.obj")
~~~

An MTL file holds the colors, the opacity, the metal, the roughness, and the glow of a
material, but no glass.

### Your own shapes

`Riggle.mesh` builds a model from points and faces, for example to print a surface that
you calculate. A face holds the indices of three or more points, counterclockwise when you
look at its front. This one makes a ripple in water:

~~~ruby
require "riggle"
steps = 60
points = (0..steps).flat_map do |row|
  (0..steps).map do |column|
    x, z = [column, row].map { |step| step * 4.0 / steps - 2 }
    distance = Math.hypot(x, z) * 5
    [x, Math.cos(distance) / (1 + distance / 3), z]
  end
end
faces = steps.times.flat_map do |row|
  steps.times.map do |column|
    corner = row * (steps + 1) + column
    [corner, corner + steps + 1, corner + steps + 2, corner + 1]
  end
end
gold = Riggle::Material.new(name: "gold", base_color_factor: [1.0, 0.7, 0.2, 1.0], metallic: 0.2, roughness: 0.4)

ripple = Riggle.mesh(points, faces, normals: :smooth, material: gold)
ripple.write_glb("ripple.glb")
ripple.write_stl("ripple.stl")
~~~

`normals: :smooth` suits round shapes and `:flat` shapes with edges, such as a box. `colors:`
takes `[red, green, blue]` from 0 to 1 for each point, and `uvs:` the texture coordinates
`[u, v]`. Points can also be objects with `x`, `y`, and `z`, such as the vectors of Larb.

### Animations

Pose an animated glTF model before you read its primitives:

~~~ruby
scene = Riggle.load("character.glb")
scene.apply_pose!(scene.animations.first.sample(1.25, loop: true))
primitives = scene.world_primitives
~~~

`animation.name` and `animation.duration`, in seconds, help to pick a clip. `sample`
returns a hash from node indices to `:translation`, `:rotation`, `:scale`, and
`:weights`. Mix two of them with `blend_poses`, for example to fade from one clip to
another within 0.3 seconds. A weight of 0 is the first pose and 1 the second:

~~~ruby
walk, run = %w[walk run].map { |name| scene.animations.find { |animation| animation.name == name } }
fade = time_since_switch / 0.3
scene.apply_pose!(scene.blend_poses(walk.sample(time, loop: true), run.sample(time, loop: true), fade))
~~~

A node that only one clip moves blends with its loaded position. `apply_pose!` keeps the
nodes that a pose does not mention where they are. Call `scene.reset_pose!` first to
switch to a clip that moves fewer nodes.

To use dual quaternion skinning, or to deform only one node, call the steps
yourself:

~~~ruby
node = scene.nodes.find(&:mesh)
skin = scene.skins[node.skin] if node.skin
node.mesh.primitives.each do |primitive|
  morphed = primitive.morph(node.weights)
  positions = Riggle::Skinning.apply(morphed, skin, scene, method: :dqs)
  normals = Riggle::Skinning.apply_normals(morphed, skin, scene, method: :dqs)
end
~~~

Use `scene.world_matrices` to place every node; it returns one matrix per entry of
`scene.nodes`.

A glTF material has `base_color_factor`, `metallic`, `roughness`, and `emissive`,
which includes `KHR_materials_emissive_strength`. `metallic_roughness_texture` and
`emissive_texture` are set when an image refines those values. `normal_texture` tilts the
surface at each point, by `normal_scale` more or less, and is decoded when you first read its
`image`. The previews of Riggle ignore it. `double_sided` asks for
both sides of each face, `unlit` for the base color without lighting
(`KHR_materials_unlit`), and `alpha_mode` `"MASK"` hides what has less alpha than
`alpha_cutoff`. `transmission` is the part of the light that passes through, from 0 to 1
for clear glass, and `ior` the index of refraction (`KHR_materials_transmission` and
`KHR_materials_ior`). Of older materials that have only
`KHR_materials_pbrSpecularGlossiness`, Riggle reads the diffuse color, its texture, and
the glossiness, but no specular color. The texture of a
glTF material is a `Tessel::Image` in
`base_color_texture.image`. `primitive.uvs` already includes the offset, rotation,
and scale of `KHR_texture_transform`, so you can sample the image with them
directly. `image` is `nil` for an image that was not loaded and for OBJ materials,
and `path` still names an external file. To see the texture of a model with WebP
images, convert the images to PNG and change their `uri` in the glTF file.

When RBGL is available, convert a primitive with:

~~~ruby
vertex_buffer, index_buffer = primitive.to_rbgl
context.bind_vertex_buffer(vertex_buffer)
context.bind_index_buffer(index_buffer)
context.draw_elements(primitive.mode, primitive.indices.length)
~~~

Play an animation in an RBGL window:

~~~ruby
require "rbgl"
require "riggle"

scene = Riggle.load("character.glb")
animation = scene.animations.first
bounds = scene.bounds
eye = bounds.center + Riggle::Vec3.new(x: 0, y: 0, z: bounds.radius * 3)
camera = Larb::Mat4.perspective(Math::PI / 4, 4.0 / 3, bounds.radius * 0.1, bounds.radius * 10) *
         Larb::Mat4.look_at(eye, bounds.center, Larb::Vec3.up)
pipeline = RBGL::Engine::Pipeline.create do
  vertex do |input, uniforms, output|
    output.position = uniforms.camera * input.position.to_vec4
    output.normal = input.normal
  end
  fragment do |input, _uniforms, output|
    light = 0.3 + 0.7 * [input.normal.normalize.z, 0].max
    output.color = Larb::Color.new(light, light, light, 1)
  end
end

time = 0
RBGL::GUI::Window.new(width: 320, height: 240).run do |context, delta_time|
  time += delta_time
  scene.apply_pose!(animation.sample(time, loop: true))
  context.clear(color: Larb::Color.black)
  context.bind_pipeline(pipeline)
  context.set_uniform(:camera, camera)
  scene.world_primitives.each do |primitive|
    vertex_buffer, index_buffer = primitive.to_rbgl(layout: :position_normal_uv, warnings: false)
    context.bind_vertex_buffer(vertex_buffer)
    context.bind_index_buffer(index_buffer)
    context.draw_elements(primitive.mode, primitive.indices.length)
  end
end
~~~

Riggle matrices are row-major and Larb matrices are column-major. Convert one
with `Larb::Mat4.new(matrix.values).transpose`.

Pass an <code>RBGL::Engine::VertexLayout</code> to select an explicit layout.

## Development

~~~sh
bundle install
bundle exec rake verify
~~~

## Contributing

Bug reports and pull requests are welcome at [rbgfx/riggle](https://github.com/rbgfx/riggle).

## License

[MIT](LICENSE.txt)
