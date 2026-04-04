class DocumentChannel < ApplicationCable::Channel
  def subscribed
    @document = Document.find(params[:document_id])
    stream_from "document_#{@document.id}"

    # Send initial sync to the connecting client
    transmit({
      type: "sync_step1",
      data: Base64.strict_encode64(@document.ydoc_binary || "")
    })
  end

  def unsubscribed
    stop_all_streams
  end

  def receive(data)
    case data["type"]
    when "sync_update"
      handle_sync_update(data)
    when "awareness"
      handle_awareness(data)
    end
  end

  private

  def handle_sync_update(data)
    update_binary = Base64.strict_decode64(data["data"])

    @document.reload
    @document.apply_update(update_binary)

    # Broadcast update to all other clients (they filter by origin)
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
