# frozen_string_literal: true

module Riggle
  module OBJ
    module_function

    # Writes chair.obj, chair.mtl with the materials, and chair_1.png and so on with the textures.
    def write(path, primitives)
      drawn = primitives.reject { |primitive| (primitive.indices || primitive.positions).empty? }
      raise ArgumentError, "there is nothing to write" if drawn.empty?

      stem = path.to_s.delete_suffix(File.extname(path))
      materials = drawn.map(&:material).uniq(&:object_id)
      names = unique_names(materials)
      # Reads all images before it writes one, because the model may come from the same folder.
      textures = MTL.textures(materials, File.basename(stem))
      counts = [0, 0, 0]
      shapes = drawn.map { |primitive| "usemtl #{names[primitive.material.object_id]}\n#{shape(primitive, counts)}" }
      textures.each_value { |name, bytes| File.binwrite(File.join(File.dirname(path), name), bytes) if name }
      File.binwrite("#{stem}.mtl", MTL.generate(materials, names, textures))
      File.binwrite(path, "# Written by Riggle\nmtllib #{File.basename(stem)}.mtl\n#{shapes.join}")
      path
    end

    # A name ends at the end of its line, and each one stands for one material.
    def unique_names(materials)
      taken = {}
      materials.to_h do |material|
        name = material&.name.to_s.split.join(" ")
        name = "default" if name.empty?
        name = (2..).lazy.map { |number| "#{name}_#{number}" }.find { |candidate| !taken[candidate] } if taken[name]
        taken[name] = true
        [material.object_id, name]
      end
    end
    private_class_method :unique_names

    # Counts are the positions, texture coordinates, and normals before this shape, because OBJ files number them throughout.
    def shape(primitive, counts)
      indices = primitive.indices || (0...primitive.positions.length).to_a
      used = indices.uniq
      lines = used.map { |index| "v #{numbers(primitive.positions[index].to_a + (primitive.colors ? (primitive.colors[index]&.to_a || [1, 1, 1]).first(3) : []))}" }
      # Points have only a position, and lines no normals.
      uvs = primitive.uvs&.values_at(*used) unless primitive.mode == :points
      lines.concat(uvs.map { |uv| "vt #{numbers(uv ? [uv.x, 1.0 - uv.y] : [0, 0])}" }) if uvs
      normals = primitive.normals&.values_at(*used) if primitive.mode == :triangles
      normals = nil if normals&.any?(&:nil?)
      lines.concat(normals.map { |normal| "vn #{numbers(normal.to_a)}" }) if normals

      corners = used.each_with_index.to_h do |index, place|
        position, uv, normal = counts.map { |count| count + place + 1 }
        parts = [position, (uv if uvs), (normal if normals)]
        [index, parts.join("/").sub(%r{/+\z}, "")]
      end
      counts.map!.with_index { |count, place| [true, uvs, normals][place] ? count + used.length : count }
      keyword, size = { triangles: ["f", 3], lines: ["l", 2], points: ["p", 1] }.fetch(primitive.mode)
      lines.concat(corners.values_at(*indices).each_slice(size).map { |corner| "#{keyword} #{corner.join(" ")}" })
      lines.join("\n") << "\n"
    end
    private_class_method :shape

    def numbers(values) = values.map { |value| format("%.9g", value) }.join(" ")
    private_class_method :numbers
  end

  module MTL
    module_function

    # Returns the name and the bytes of the file for each texture.
    def textures(materials, stem)
      references = materials.compact.flat_map { |material| [material.base_color_texture, material.emissive_texture, material.normal_texture] }.compact.uniq(&:object_id)
      number = 0
      references.to_h do |reference|
        bytes = GLB.image_bytes(reference)
        [reference.object_id, bytes && ["#{stem}_#{number += 1}.#{bytes.start_with?("\x89PNG".b) ? "png" : "jpg"}", bytes]]
      end
    end

    def generate(materials, names, textures)
      materials.map do |material|
        color = material&.base_color_factor || [1, 1, 1, 1]
        values = { "Kd" => color.first(3), "d" => color[3], "Ke" => material&.emissive, "Pm" => material&.metallic, "Pr" => material&.roughness }.compact
        maps = { "map_Kd" => material&.base_color_texture, "map_Ke" => material&.emissive_texture, "norm" => material&.normal_texture }.compact.filter_map { |keyword, texture| [keyword, textures[texture.object_id]&.first] if textures[texture.object_id] }
        ["newmtl #{names[material.object_id]}", *values.map { |keyword, value| "#{keyword} #{Array(value).map { |part| format("%.9g", part) }.join(" ")}" }, *maps.map { |map| map.join(" ") }].join("\n") << "\n"
      end.join("\n")
    end
  end
end
