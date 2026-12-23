<h1 align="center">Riggle</h1>

<p align="center">OBJ and glTF loading with CPU skinning for Ruby graphics.</p>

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
- Node transforms, materials, animation channels, and multiple scenes.
- Linear blend skinning (LBS) and dual quaternion skinning (DQS).
- Morph targets with animated weights.
- Bounding boxes of posed scenes and primitives.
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
- [Tessel](https://github.com/rbgfx/tessel) is optional and only needed to decode glTF images. Pass `load_images: false` to load without it. Tessel does not decode JPEG or WebP. Riggle prints a warning that names such images and loads the rest of the file.

## Quick Start

~~~ruby
require "riggle"

scene = Riggle.load("model.obj", normals: :smooth)
primitive = scene.meshes.first.primitives.first
puts primitive.positions.length
~~~

Place every mesh of a model in the world. This works the same for OBJ and glTF
files:

~~~ruby
Riggle.load("room.glb").each_mesh do |mesh, matrix, node|
  mesh.primitives.each do |primitive|
    positions = primitive.positions.map { |position| matrix.transform(position) }
  end
end
~~~

A glTF file can hold several scenes. `each_mesh` visits the default one. Pass an
entry of `scene.scenes` to visit another, such as
`scene.each_mesh(scene.scenes.last)`. The matrix of a skinned mesh is the
identity, because skinning already returns world positions. `node` is `nil` for
OBJ files.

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

`primitive.mode` is `:triangles`, `:lines`, or `:points`, and says how to read
`primitive.indices`. glTF files can mix them. OBJ files hold only `:triangles`.
Texture coordinates start at the top left of the image for both formats, as in
RBGL.

`normals: :smooth` generates normals only where the file has none, and works for
OBJ and glTF files. Use `:force_smooth` to replace existing normals, or `:flat`
for one normal per face. `:flat` gives every face its own vertices.

Pose a glTF model, then morph and skin each primitive of a node:

~~~ruby
scene = Riggle.load("character.glb")
scene.apply_pose!(scene.animations.first.sample(1.25, loop: true))

node = scene.nodes.find(&:mesh)
skin = scene.skins[node.skin] if node.skin
node.mesh.primitives.each do |primitive|
  morphed = primitive.morph(node.weights)
  positions = Riggle::Skinning.apply(morphed, skin, scene)
  normals = Riggle::Skinning.apply_normals(morphed, skin, scene)
end
~~~

Use `scene.world_matrices` to place every node; it returns one matrix per entry of
`scene.nodes`.

The texture of a glTF material is a `Tessel::Image` in
`base_color_texture.image`. `primitive.uvs` already includes the offset, rotation,
and scale of `KHR_texture_transform`, so you can sample the image with them
directly. `image` is `nil` for an image that was not loaded and for OBJ materials,
and `path` still names an external file. To see the texture of a model with JPEG
images, convert the images to PNG and change their `uri` in the glTF file.

When RBGL is available, convert a primitive with:

~~~ruby
vertex_buffer, index_buffer = primitive.to_rbgl
context.bind_vertex_buffer(vertex_buffer)
context.bind_index_buffer(index_buffer)
context.draw_elements(primitive.mode, primitive.indices.length)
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
