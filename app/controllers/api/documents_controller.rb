module Api
  class DocumentsController < ApplicationController
    def index
      documents = Document.all.select(:id, :title, :created_at, :updated_at)
      render json: documents
    end

    def show
      document = Document.find(params[:id])
      render json: {
        id: document.id,
        title: document.title,
        content_json: document.content_json,
        ydoc_binary: document.ydoc_binary ? Base64.strict_encode64(document.ydoc_binary) : nil,
        created_at: document.created_at,
        updated_at: document.updated_at
      }
    end

    def create
      document = Document.new(document_params)
      if document.save
        render json: { id: document.id, title: document.title }, status: :created
      else
        render json: { errors: document.errors.full_messages }, status: :unprocessable_entity
      end
    end

    def replace_content
      document = ReplaceYdocContent.call(
        document_id: params[:id],
        content_json: params.require(:content_json)
      )
      render json: {
        id: document.id,
        title: document.title,
        content_json: document.content_json,
        ydoc_binary_size: document.ydoc_binary&.bytesize,
        updated_at: document.updated_at
      }
    end

    private

    def document_params
      params.permit(:title)
    end
  end
end
