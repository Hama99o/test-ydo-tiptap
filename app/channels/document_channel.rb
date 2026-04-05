class DocumentChannel < ApplicationCable::Channel
  def subscribed
    @document = Document.find(params[:document_id])
    stream_from "document_#{@document.id}"

    binary = @document.ydoc_binary || ""
    Rails.logger.info "[DocumentChannel] Client #{client_id} subscribed to document #{@document.id} (binary: #{binary.bytesize} bytes)"

    transmit({
      type: "sync_step1",
      data: Base64.strict_encode64(binary.dup.force_encoding("BINARY")),
      content_json: @document.content_json
    })
  end

  def unsubscribed
    Rails.logger.info "[DocumentChannel] Client #{client_id} unsubscribed"
    stop_all_streams
  end

  def receive(data)
    Rails.logger.info "[DocumentChannel] Received type=#{data['type']} from client #{client_id}"

    case data["type"]
    when "sync_update"
      handle_sync_update(data)
    when "awareness"
      handle_awareness(data)
    else
      Rails.logger.info "[DocumentChannel] Unknown message type: #{data['type']}"
    end
  rescue StandardError => e
    Rails.logger.error "[DocumentChannel] ERROR: #{e.class} - #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
  end

  private

  def handle_sync_update(data)
    update_binary = Base64.strict_decode64(data["data"])
    Rails.logger.info "[DocumentChannel] sync_update: #{update_binary.bytesize} bytes, content_json present=#{data['content_json'].present?}"

    @document.reload
    @document.apply_update(update_binary, content_json: data["content_json"])
    Rails.logger.info "[DocumentChannel] Document #{@document.id} saved! ydoc_binary=#{@document.ydoc_binary&.bytesize} bytes"

    ActionCable.server.broadcast(
      "document_#{@document.id}",
      {
        type: "sync_update",
        data: data["data"],
        origin: client_id
      }
    )
  end

  def handle_awareness(data)
    ActionCable.server.broadcast(
      "document_#{@document.id}",
      {
        type: "awareness",
        data: data["data"],
        client_id: client_id
      }
    )
  end
end
