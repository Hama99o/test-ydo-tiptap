# Replaces a document's content_json and ydoc_binary from Tiptap JSON.
#
# Usage:
#   ReplaceYdocContent.call(document_id: 1, content_json: {
#     type: "doc",
#     content: [
#       { type: "paragraph", content: [{ type: "text", text: "Hello" }] },
#       { type: "heading", attrs: { level: 2 }, content: [{ type: "text", text: "Title" }] },
#       { type: "paragraph", content: [
#         { type: "text", text: "bold", marks: [{ type: "bold" }] },
#         { type: "text", text: " normal" }
#       ] }
#     ]
#   })
class ReplaceYdocContent
  def self.call(document_id:, content_json:)
    new(document_id:, content_json:).call
  end

  def initialize(document_id:, content_json:)
    @document = Document.find(document_id)
    parsed = content_json.is_a?(String) ? JSON.parse(content_json) : content_json
    normalized = normalize(parsed.deep_stringify_keys)
    @content_json = clean_content(normalized)
  end

  def call
    doc = Y::Doc.new
    fragment = doc.get_xml_fragment("default")

    build_children(fragment, @content_json["content"] || [])

    @document.ydoc_binary = doc.full_diff.pack("C*")
    @document.content_json = @content_json.to_json
    @document.save!
    @document
  end

  private

  def build_children(parent, children)
    children.each { |node| build_node(parent, node) }
  end

  def build_node(parent, node)
    case node["type"]
    when "text"
      insert_text_with_marks(parent, node)
    when "doc"
      build_children(parent, node["content"] || [])
    else
      build_element(parent, node)
    end
  end

  def build_element(parent, node)
    element = parent << node["type"]

    (node["attrs"] || {}).each do |key, value|
      serialized = serialize_attr(value)
      element.send(:"attr_#{key}=", serialized) unless serialized.nil?
    end

    build_children(element, node["content"] || [])
  end

  def insert_text_with_marks(parent, node)
    text_content = node["text"] || ""
    xml_text = parent.push_text(text_content)
    marks = node["marks"] || []
    return if marks.empty?

    attrs = marks.each_with_object({}) do |mark, hash|
      hash[mark["type"]] = mark.fetch("attrs", true)
    end
    xml_text.format(0, text_content.length, attrs)
  end

  def serialize_attr(value)
    case value
    when String, Numeric then value.to_s
    when NilClass then nil # Don't store nil attrs; let ProseMirror use schema defaults
    when Array then JSON.generate(value) # Store as JSON string; JS side parses back to array
    else JSON.generate(value)
    end
  end

  # --- Table cleanup ---

  def clean_content(hash)
    return hash unless hash["content"]

    hash.merge("content" => hash["content"].map { |node| clean_node(node) })
  end

  def clean_node(node)
    return node unless node.is_a?(Hash)

    if node["type"] == "table"
      clean_table(node)
    elsif node["content"]
      node.merge("content" => node["content"].map { |child| clean_node(child) })
    else
      node
    end
  end

  def clean_table(table)
    rows = table["content"] || []
    return table if rows.empty?

    col_count = detect_column_count(rows.first)

    cleaned_rows = rows.map do |row|
      cells = row["content"] || []
      trimmed = cells.first(col_count).map { |cell| fix_cell_attrs(cell) }
      row.merge("content" => trimmed)
    end

    table.merge("content" => cleaned_rows)
  end

  def detect_column_count(header_row)
    cells = header_row["content"] || []

    # Count header cells that have actual text content
    count = cells.count { |cell| cell_has_content?(cell) }

    # Fall back to total cell count if all are empty
    count.positive? ? count : cells.length
  end

  def cell_has_content?(cell)
    (cell["content"] || []).any? do |child|
      (child["content"] || []).any? { |c| c["text"].present? }
    end
  end

  def fix_cell_attrs(cell)
    attrs = cell["attrs"]
    return cell unless attrs

    fixed = attrs.dup
    fixed["colspan"] = 1 if fixed["colspan"].to_i < 1
    fixed["rowspan"] = 1 if fixed["rowspan"].to_i < 1

    cell.merge("attrs" => fixed)
  end

  def normalize(hash)
    hash.each_with_object({}) do |(key, value), result|
      result[key] = case value
                    when String then parse_if_json(value)
                    when Array then value.map { |v| v.is_a?(Hash) ? normalize(v) : v }
                    when Hash then normalize(value)
                    else value
                    end
    end
  end

  def parse_if_json(str)
    parsed = JSON.parse(str)
    parsed.is_a?(Hash) || parsed.is_a?(Array) ? parsed : str
  rescue JSON::ParserError
    str
  end
end
