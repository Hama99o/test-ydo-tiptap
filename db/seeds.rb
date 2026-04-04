Document.find_or_create_by!(title: "Test Document") do |doc|
  puts "Created test document"
end

puts "Seed complete. Documents: #{Document.count}"
