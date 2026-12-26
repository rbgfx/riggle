# frozen_string_literal: true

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
    # `normals` are for shapes without any, and colors of glTF files are linear. Returns an RBGL framebuffer.
    def render(primitives, width: 640, height: 480, turn: 30, tilt: 20, up: :y, background: nil, normals: :flat, linear_colors: true)
      unless ::RBGL::Engine::Framebuffer.method_defined?(:downsample)
        raise UnsupportedError, "drawing a model needs rbgl 1.1.0 or newer; install it with: gem install rbgl"
      end
      primitives = primitives.reject { |primitive| (primitive.indices || primitive.positions).empty? }
      raise ArgumentError, "the model has nothing to draw" if primitives.empty?

      primitives = primitives.map { |primitive| primitive.normals ? primitive : primitive.dup }
      Normals.shade(primitives.reject(&:normals), normals)
      right, above, toward = axes(turn, tilt, up)
      context = ::RBGL::Engine::Context.new(width: width * SMOOTHING, height: height * SMOOTHING)
      context.clear(color: background ? Larb::Color.from_hex(background) : Larb::Color.transparent)
      context.set_uniforms(
        camera: camera(primitives, right, above, toward, width.fdiv(height)),
        toward: toward,
        light: (toward + above * 0.7 - right * 0.5).normalize
      )
      textures = Hash.new { |known, image| known[image] = ::RBGL::Engine::Texture.from_rgba_bytes(image.width, image.height, image.bytes) }.compare_by_identity
      order(primitives, toward).each { |primitive| draw(context, primitive, textures, linear_colors) }
      context.framebuffer.downsample(SMOOTHING)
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

    def camera(primitives, right, above, toward, aspect)
      bounds = primitives.map(&:bounds).reduce { |all, other| Bounds.around([all.min, all.max, other.min, other.max]) }
      middle = Larb::Vec3[*bounds.center.to_a]
      slope = Math.tan(FOV / 2) / MARGIN
      nearest = -Float::INFINITY
      farthest = Float::INFINITY
      distance = 0.0
      primitives.each do |primitive|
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
      translucent, solid = primitives.partition { |primitive| primitive.material&.alpha_mode == "BLEND" }
      solid + translucent.sort_by { |primitive| Larb::Vec3[*primitive.bounds.center.to_a].dot(toward) }
    end
    private_class_method :order

    def draw(context, primitive, textures, linear_colors)
      material = primitive.material || Material.new
      image = material.base_color_texture&.image if primitive.uvs
      base = (material.base_color_factor || [1, 1, 1, 1]).to_a
      base = [*base.first(3).map { |channel| channel.clamp(0, 1)**GAMMA }, base[3] || 1] if linear_colors
      context.bind_pipeline(pipeline(material, lit: primitive.mode == :triangles && !material.unlit, textured: !image.nil?, colored: !primitive.colors.nil?))
      context.set_uniforms(base: base, texels: image && textures[image], power: linear_colors ? GAMMA : 1.0, cutoff: material.alpha_cutoff || 0.5)
      vertices, indices = primitive.to_rbgl(layout: :position_normal_uv_color, warnings: false)
      context.bind_vertex_buffer(vertices)
      context.bind_index_buffer(indices)
      context.draw_elements(primitive.mode, (primitive.indices || primitive.positions).length)
    end
    private_class_method :draw

    def pipeline(material, lit:, textured:, colored:)
      result = ::RBGL::Engine::Pipeline.create do
        vertex do |input, uniforms, output|
          output.position = uniforms.camera * input.position.to_vec4
          output.normal = input.normal
          output.uv = input.uv if textured
          output.color = input.color if colored
        end
        masked = material.alpha_mode == "MASK"
        translucent = material.alpha_mode == "BLEND"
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
          output.color = Larb::Color.new(red, green, blue, translucent ? alpha : 1.0)
        end
      end
      result.cull_mode = :none
      if material.alpha_mode == "BLEND"
        result.blend_mode = :alpha
        result.depth_write = false
      end
      result.point_size = SMOOTHING * 2
      result
    end
    private_class_method :pipeline
  end
end
