class Document < ApplicationRecord
  validates :title, presence: true

  after_initialize :initialize_ydoc, if: :new_record?

  def initialize_ydoc
    return if ydoc_binary.present?

    doc = Y::Doc.new
    doc.get_text("default")
    self.ydoc_binary = doc.full_diff
    self.content_json = { type: "doc", content: [{ type: "paragraph" }] }.to_json
  end

  def apply_update(update_data)
    doc = Y::Doc.new
    doc.sync(ydoc_binary) if ydoc_binary.present?
    doc.sync(update_data)
    self.ydoc_binary = doc.full_diff
    save!
  end

  def ydoc
    doc = Y::Doc.new
    doc.sync(ydoc_binary) if ydoc_binary.present?
    doc
  end

  def update_content_from_console(new_text)
    doc = Y::Doc.new
    doc.sync(ydoc_binary) if ydoc_binary.present?

    text = doc.get_text("default")
    current = text.to_s
    text.slice!(0, current.length) if current.length.positive?
    text << new_text

    self.ydoc_binary = doc.full_diff
    self.content_json = {
      type: "doc",
      content: [{ type: "paragraph", content: [{ type: "text", text: new_text }] }]
    }.to_json
    save!
  end
end
