# frozen_string_literal: true

require "tessel"
require_relative "rbgl"

module Riggle
  # Draws a model without a window, seen from a camera that is as near as it can be.
  module Preview
    SMOOTHING = 2
    FOV = Math::PI / 6
    MARGIN = 1.08
    GAMMA = 1 / 2.2
    private_constant :SMOOTHING, :FOV, :MARGIN, :GAMMA

    module_function

    # The angles are in degrees: `turn` goes around the model from its front, and `tilt` goes up from its side.
    # `normals` are for shapes without any, and colors of glTF files are linear. With `bounds`, the picture shows
    # this space, and its scale is the same from every side. `smoothing: 1` takes less time, and so does
    # passing the `textures` of load_textures, the primitives of `shade`, and the same `buffers` to each picture of the
    # same model. `edges` is the color of lines around
    # each triangle. Returns an RBGL framebuffer.
    def render(primitives, width: 640, height: 480, turn: 30, tilt: 20, up: :y, background: nil, normals: :flat, linear_colors: true, zoom: 1, bounds: nil, edges: nil, smoothing: SMOOTHING, textures: load_textures(primitives, [width, height].max), buffers: {}.compare_by_identity)
      # Older versions darken translucent colors over a transparent background.
      if Gem::Version.new(::RBGL::VERSION) < Gem::Version.new("1.2.0")
        raise UnsupportedError, "drawing a model needs rbgl 1.2.0 or newer; install it with: gem install rbgl"
      end
      raise UnsupportedError, "drawing edges needs rbgl 1.5.0 or newer; install it with: gem install rbgl" if edges && !::RBGL::Engine::Pipeline.method_defined?(:depth_bias=)

      primitives = primitives.reject { |primitive| (primitive.indices || primitive.positions).empty? }
      raise ArgumentError, "the model has nothing to draw" if primitives.empty?

      primitives = shade(primitives, normals)
      right, above, toward = axes(turn, tilt, up)
      context = ::RBGL::Engine::Context.new(width: width * smoothing, height: height * smoothing)
      context.clear(color: background ? Larb::Color.from_hex(background) : Larb::Color.transparent)
      context.set_uniforms(
        camera: Larb::Mat4.scaling(zoom, zoom, 1) * camera(primitives, right, above, toward, width.fdiv(height), bounds),
        toward: toward,
        light: (toward + above * 0.7 - right * 0.5).normalize
      )
      order(primitives, toward).each { |primitive| draw(context, primitive, textures, buffers, linear_colors, smoothing) }
      draw_edges(context, primitives.select { |primitive| primitive.mode == :triangles }, buffers, Larb::Color.from_hex(edges)) if edges
      smoothing == 1 ? context.framebuffer : context.framebuffer.downsample(smoothing)
    end

    # Gives normals to the triangles without any, and leaves the given primitives as they are.
    def shade(primitives, normals)
      primitives = primitives.map { |primitive| primitive.normals || primitive.mode != :triangles ? primitive : primitive.dup }
      Normals.shade(primitives.reject(&:normals), normals)
      primitives
    end

    # The size is how many pixels of a picture a model fills.
    def load_textures(primitives, size)
      references = primitives.select(&:uvs).flat_map { |primitive| [primitive.material&.base_color_texture, primitive.material&.emissive_texture] }
      references.compact.each_with_object({}.compare_by_identity) { |reference, known| known[reference] = texture(reference, size) unless known.key?(reference) }
    end

    # The directions to the right, to the top, and to the viewer of the picture.
    def axes(turn, tilt, up)
      side, top = [turn, tilt].map { |degrees| degrees * Math::PI / 180 }
      vectors = [
        [Math.cos(side), 0.0, -Math.sin(side)],
        [-Math.sin(side) * Math.sin(top), Math.cos(top), -Math.cos(side) * Math.sin(top)],
        [Math.sin(side) * Math.cos(top), Math.sin(top), Math.cos(side) * Math.cos(top)]
      ]
      vectors.map { |x, y, z| up == :z ? Larb::Vec3[x, -z, y] : Larb::Vec3[x, y, z] }
    end
    private_class_method :axes

    # The space that all of these shapes or spaces take.
    def around(shapes)
      spaces = shapes.map { |shape| shape.is_a?(Bounds) ? shape : shape.bounds }
      Bounds.around(spaces.flat_map { |space| [space.min, space.max] })
    end

    def camera(primitives, right, above, toward, aspect, fixed)
      bounds = fixed || around(primitives)
      middle = Larb::Vec3[*bounds.center.to_a]
      slope = Math.tan(FOV / 2) / MARGIN
      nearest = -Float::INFINITY
      farthest = Float::INFINITY
      distance = 0.0
      if fixed
        # The sphere around the space fits from every side.
        nearest = (Larb::Vec3[*bounds.max.to_a] - middle).length
        farthest = -nearest
        distance = nearest * Math.sqrt(1 + 1 / (slope * [aspect, 1].min)**2)
      end
      (fixed ? [] : primitives).each do |primitive|
        # Files can hold vertices that nothing uses.
        (primitive.indices ? primitive.positions.values_at(*primitive.indices.uniq) : primitive.positions).each do |position|
          offset = Larb::Vec3[position.x, position.y, position.z] - middle
          depth = offset.dot(toward)
          nearest = depth if depth > nearest
          farthest = depth if depth < farthest
          needed = depth + [offset.dot(right).abs / aspect, offset.dot(above).abs].max / slope
          distance = needed if needed > distance
        end
      end
      distance = 1.0 if distance.zero?
      near = [(distance - nearest) * 0.9, distance * 0.001].max
      Larb::Mat4.perspective(FOV, aspect, near, (distance - farthest) * 1.1 + near) * Larb::Mat4.look_at(middle + toward * distance, middle, above)
    end
    private_class_method :camera

    # Translucent parts come last, from back to front.
    def order(primitives, toward)
      translucent, solid = primitives.partition { |primitive| translucent?(primitive.material) }
      solid + translucent.sort_by { |primitive| Larb::Vec3[*primitive.bounds.center.to_a].dot(toward) }
    end
    private_class_method :order

    # The loader of OBJ files leaves the images in their files.
    def texture(reference, size)
      image = reference.image
      if !image && reference.path && File.file?(reference.path)
        image = Riggle.decode_image(File.binread(reference.path), size)
      end
      return ::RBGL::Engine::Texture.from_rgba_bytes(image.width, image.height, image.bytes) if image

      warn "Riggle: drew without a texture that is missing or has an unknown format: #{reference.path || "in the model"}"
    rescue Tessel::DecodeError, Tessel::UnsupportedError => error
      warn "Riggle: drew without a texture: #{reference.path}: #{error.message}"
    end
    private_class_method :texture

    # Only glTF files name the kind of their transparency. Some exporters of OBJ files write 0 for solid materials.
    def translucent?(material)
      return material.alpha_mode == "BLEND" if material&.alpha_mode

      alpha = material&.base_color_factor&.[](3) || 1
      alpha.positive? && alpha < 1
    end
    private_class_method :translucent?

    def draw(context, primitive, textures, buffers, linear_colors, smoothing)
      material = primitive.material || Material.new
      texels, glow_texels = [material.base_color_texture, material.emissive_texture].map { |reference| textures[reference] if reference && primitive.uvs }
      power = linear_colors ? GAMMA : 1.0
      base = (material.base_color_factor || [1, 1, 1, 1]).to_a
      base = [*base.first(3).map { |channel| channel.clamp(0, 1)**power }, base[3] || 1]
      glow = material.emissive.to_a.first(3).map { |channel| channel.clamp(0, 1)**power }
      glowing = glow.any?(&:positive?)
      context.bind_pipeline(pipeline(material, lit: primitive.mode == :triangles && !material.unlit, textured: !texels.nil?, colored: !primitive.colors.nil?, glowing: glowing, glow_textured: glowing && !glow_texels.nil?, smoothing: smoothing))
      context.set_uniforms(base: base, glow: glow, texels: texels, glow_texels: glow_texels, power: power, cutoff: material.alpha_cutoff || 0.5)
      draw_elements(context, primitive, buffers)
    end
    private_class_method :draw

    def draw_edges(context, primitives, buffers, color)
      context.bind_pipeline(::RBGL::Engine::Pipeline.create do
        vertex { |input, uniforms, output| output.position = uniforms.camera * input.position.to_vec4 }
        fragment { |_, _, output| output.color = color }
        self.cull_mode = :none
        self.wireframe = true
        self.depth_bias = -0.002
      end)
      primitives.each { |primitive| draw_elements(context, primitive, buffers) }
    end
    private_class_method :draw_edges

    def draw_elements(context, primitive, buffers)
      vertices, indices = buffers[primitive] ||= begin
        layout = ::RBGL::Engine::VertexLayout.new do
          attribute :position, 3
          attribute :normal, 3
          attribute :uv, 2 if primitive.uvs
          attribute :color, 4 if primitive.colors
        end
        primitive.to_rbgl(layout: layout, warnings: false)
      end
      context.bind_vertex_buffer(vertices)
      context.bind_index_buffer(indices)
      context.draw_elements(primitive.mode, (primitive.indices || primitive.positions).length)
    end
    private_class_method :draw_elements

    def pipeline(material, lit:, textured:, colored:, glowing:, glow_textured:, smoothing:)
      translucent = translucent?(material)
      result = ::RBGL::Engine::Pipeline.create do
        vertex do |input, uniforms, output|
          output.position = uniforms.camera * input.position.to_vec4
          output.normal = input.normal
          output.uv = input.uv if textured || glow_textured
          output.color = input.color if colored
        end
        masked = material.alpha_mode == "MASK"
        fragment do |input, uniforms, output|
          red, green, blue, alpha = uniforms.base
          if textured
            texel = uniforms.texels.sample(input.uv.x, input.uv.y)
            red *= texel.r
            green *= texel.g
            blue *= texel.b
            alpha *= texel.a
          end
          if colored
            color = input.color
            red *= color.r**uniforms.power
            green *= color.g**uniforms.power
            blue *= color.b**uniforms.power
            alpha *= color.a
          end
          discard if masked && alpha < uniforms.cutoff
          if lit
            normal = input.normal
            facing = normal.dot(uniforms.light)
            facing = -facing if normal.dot(uniforms.toward).negative?
            length = normal.length
            light = 0.35 + 0.65 * (length.zero? ? 1 : (facing / length).clamp(0, 1))
            red *= light
            green *= light
            blue *= light
          end
          if glowing
            glow_red, glow_green, glow_blue = uniforms.glow
            if glow_textured
              texel = uniforms.glow_texels.sample(input.uv.x, input.uv.y)
              glow_red *= texel.r
              glow_green *= texel.g
              glow_blue *= texel.b
            end
            red = glow_red if glow_red > red
            green = glow_green if glow_green > green
            blue = glow_blue if glow_blue > blue
          end
          output.color = Larb::Color.new(red, green, blue, translucent ? alpha : 1.0)
        end
      end
      result.cull_mode = :none
      if translucent
        result.blend_mode = :alpha
        result.depth_write = false
      end
      result.point_size = smoothing * 2
      result
    end
    private_class_method :pipeline
  end
end
