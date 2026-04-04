class CreateDocuments < ActiveRecord::Migration[8.1]
  def change
    create_table :documents do |t|
      t.string :title
      t.text :content_json
      t.binary :ydoc_binary

      t.timestamps
    end
  end
end
