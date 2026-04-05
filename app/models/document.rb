class Document < ApplicationRecord
  validates :title, presence: true

  after_initialize :initialize_ydoc, if: :new_record?

  def initialize_ydoc
    return if ydoc_binary.present?

    doc = Y::Doc.new
    doc.get_xml_fragment("default")
    self.ydoc_binary = doc.full_diff.pack("C*")
    self.content_json = { type: "doc", content: [{ type: "paragraph" }] }.to_json
  end

  def apply_update(update_data, content_json: nil)
    doc = Y::Doc.new
    sync_from_binary(doc)
    doc.sync(to_byte_array(update_data))
    self.ydoc_binary = doc.full_diff.pack("C*")
    self.content_json = content_json if content_json.present?
    save!
  end

  def ydoc
    doc = Y::Doc.new
    sync_from_binary(doc)
    doc
  end

  def update_content_from_console(new_text)
    doc = Y::Doc.new
    sync_from_binary(doc)

    text = doc.get_text("default")
    current = text.to_s
    text.slice!(0, current.length) if current.length.positive?
    text << new_text

    self.ydoc_binary = doc.full_diff.pack("C*")
    self.content_json = {
      type: "doc",
      content: [{ type: "paragraph", content: [{ type: "text", text: new_text }] }]
    }.to_json
    save!
  end

  private

  def sync_from_binary(doc)
    return unless ydoc_binary.present?

    doc.sync(to_byte_array(ydoc_binary))
  end

  def to_byte_array(data)
    return data if data.is_a?(Array)

    data.bytes
  end
end
