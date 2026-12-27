# frozen_string_literal: true

module Riggle
  # One mesh with the materials and textures of its primitives, in a single file.
  module GLB
    MODES = { points: 0, lines: 1, triangles: 4 }.freeze
    # The default material of glTF is a metal, which looks black in many viewers.
    PLAIN = Material.new.freeze
    IMAGE_TYPES = { "\x89PNG".b => "image/png", "\xFF\xD8\xFF".b => "image/jpeg" }.freeze
    private_constant :MODES, :PLAIN, :IMAGE_TYPES

    module_function

    def write(path, primitives)
      drawn = primitives.reject { |primitive| (primitive.indices || primitive.positions).empty? }
      raise ArgumentError, "there is nothing to write" if drawn.empty?

      json = { asset: { version: "2.0", generator: "Riggle #{VERSION}" }, scene: 0, scenes: [{ nodes: [0] }], nodes: [{ mesh: 0 }], bufferViews: [], accessors: [] }
      data = "".b
      materials = drawn.map { |primitive| primitive.material || PLAIN }.uniq(&:object_id)
      places = materials.each_with_index.to_h { |material, index| [material.object_id, index] }
      json[:meshes] = [{ primitives: drawn.map { |primitive| { **geometry(json, data, primitive), material: places[(primitive.material || PLAIN).object_id] } } }]
      add_materials(json, data, materials)
      json[:buffers] = [{ byteLength: data.bytesize }]

      text = JSON.generate(json)
      text += " " * (-text.bytesize % 4)
      File.binwrite(path, ["glTF", 2, 28 + text.bytesize + data.bytesize, text.bytesize, "JSON", text, data.bytesize, "BIN", data].pack("a4L<3a4a*L<a4a*"))
      path
    end

    # Leaves out the vertices that no index refers to, because glTF primitives can share vertex data.
    def geometry(json, data, primitive)
      used = primitive.indices ? primitive.indices.uniq.sort : (0...primitive.positions.length).to_a
      add = ->(values, type) { accessor(json, data, values.flatten.pack("e*"), 5126, type, used.length, 34_962) }
      positions = primitive.positions.values_at(*used).map(&:to_a)
      attributes = { POSITION: add.call(positions, "VEC3") }
      limits = [:min, :max].to_h { |name| [name, single(positions.transpose.map(&name))] }
      raise ArgumentError, "the model is too large for a GLB file" unless limits.values.flatten.all?(&:finite?)

      json[:accessors].last.update(limits)
      if primitive.normals&.none?(&:nil?)
        attributes[:NORMAL] = add.call(primitive.normals.values_at(*used).map { |normal| normal.dot(normal).zero? ? [0, 0, 1] : normal.normalize.to_a }, "VEC3")
      end
      attributes[:TEXCOORD_0] = add.call(primitive.uvs.values_at(*used).map { |uv| uv&.to_a || [0, 0] }, "VEC2") if primitive.uvs
      attributes[:COLOR_0] = add.call(primitive.colors.values_at(*used).map { |color| color&.to_a || [1, 1, 1, 1] }, "VEC4") if primitive.colors
      result = { mode: MODES.fetch(primitive.mode), attributes: attributes }
      return result unless primitive.indices

      vertices = used.each_with_index.to_h
      # The highest number of each type is reserved.
      template, type = used.length < 65_536 ? ["S<*", 5123] : ["L<*", 5125]
      result.merge(indices: accessor(json, data, vertices.values_at(*primitive.indices).pack(template), type, "SCALAR", primitive.indices.length, 34_963))
    end
    private_class_method :geometry

    # Rounds numbers as the file does, because the limits have to match its vertices.
    def single(values) = values.pack("e*").unpack("e*")
    private_class_method :single

    def accessor(json, data, bytes, component, type, count, target)
      json[:accessors] << { bufferView: view(json, data, bytes, target: target), componentType: component, count: count, type: type }
      json[:accessors].length - 1
    end
    private_class_method :accessor

    def view(json, data, bytes, **options)
      json[:bufferViews] << { buffer: 0, byteOffset: data.bytesize, byteLength: bytes.bytesize, **options }
      data << bytes << "\0" * (-bytes.bytesize % 4)
      json[:bufferViews].length - 1
    end
    private_class_method :view

    def add_materials(json, data, materials)
      textures = Hash.new { |known, reference| known[reference] = texture(json, data, reference) }.compare_by_identity
      json[:materials] = materials.map { |material| material_json(material, ->(reference) { reference && textures[reference] }) }
      extensions = json[:materials].flat_map { |material| material.fetch(:extensions, {}).keys }.uniq
      json[:extensionsUsed] = extensions if extensions.any?
    end
    private_class_method :add_materials

    def material_json(material, texture)
      color = (material.base_color_factor || [1, 1, 1, 1]).map { |value| value.clamp(0, 1) }
      emissive = material.emissive || [0, 0, 0]
      strength = [1, *emissive].max
      alpha_mode = material.alpha_mode || (color[3] < 1 ? "BLEND" : "OPAQUE")
      extensions = {
        KHR_materials_emissive_strength: ({ emissiveStrength: strength } if strength > 1),
        KHR_materials_ior: ({ ior: material.ior } if material.ior && material.ior != 1.5),
        KHR_materials_transmission: ({ transmissionFactor: material.transmission } if material.transmission&.positive?),
        KHR_materials_unlit: ({} if material.unlit)
      }.compact
      {
        name: material.name,
        pbrMetallicRoughness: {
          baseColorFactor: color, baseColorTexture: texture.call(material.base_color_texture),
          metallicFactor: material.metallic || 0, roughnessFactor: material.roughness || 1,
          metallicRoughnessTexture: texture.call(material.metallic_roughness_texture)
        }.compact,
        emissiveFactor: emissive.map { |value| (value.to_f / strength).clamp(0, 1) }, emissiveTexture: texture.call(material.emissive_texture),
        normalTexture: texture.call(material.normal_texture)&.merge(scale: material.normal_scale || 1),
        alphaMode: alpha_mode, alphaCutoff: (material.alpha_cutoff if alpha_mode == "MASK"),
        doubleSided: material.double_sided || false, extensions: (extensions if extensions.any?)
      }.compact
    end
    private_class_method :material_json

    def texture(json, data, reference)
      bytes = image_bytes(reference)
      return unless bytes

      type = IMAGE_TYPES.find { |signature, _type| bytes.start_with?(signature) }.last
      (json[:images] ||= []) << { bufferView: view(json, data, bytes), mimeType: type }
      (json[:textures] ||= []) << { source: json[:images].length - 1 }
      { index: json[:textures].length - 1 }
    end
    private_class_method :texture

    # Copies the PNG or JPEG file of an image that is not loaded, and writes all others as PNG. Warns about images that it cannot read.
    def image_bytes(reference)
      return reference.encoded if reference.encoded&.start_with?(*IMAGE_TYPES.keys)

      bytes = File.binread(reference.path) if !reference.image && reference.path && File.file?(reference.path)
      return bytes if !reference.image && bytes&.start_with?(*IMAGE_TYPES.keys)

      require "tessel"
      begin
        return Tessel::PNG.encode(reference.image || Tessel.decode(bytes)) if reference.image || bytes
      rescue Tessel::UnsupportedError
        # The warning below names the image.
      end
      warn("Riggle: left out a texture that is missing or has an unknown format: #{reference.path || "in the model"}")
    end
  end
end
