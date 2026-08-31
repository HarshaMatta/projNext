require 'xcodeproj'

project_path = 'Next.xcodeproj'
project = Xcodeproj::Project.open(project_path)

# Find targets
next_target = project.targets.find { |t| t.name == 'Next' }
widget_target = project.targets.find { |t| t.name == 'nextWidgetExtension' } || project.targets.find { |t| t.name == 'nextWidget' }

if next_target.nil? || widget_target.nil?
  puts "Targets not found"
  exit 1
end

# Create group if it doesn't exist
next_group = project.main_group.find_subpath('Next', false)
core_group = next_group.find_subpath('Core', false)
widget_group = core_group.find_subpath('Widget', true)
widget_group.set_source_tree('<group>')
widget_group.set_path('Widget')

# Add files to group and targets
Dir.glob('Next/Core/Widget/**/*.swift').each do |file_path|
  filename = File.basename(file_path)
  # Check if file already in group
  file_ref = widget_group.files.find { |f| f.path == filename }
  unless file_ref
    file_ref = widget_group.new_file(filename)
  end
  
  # Add to targets
  [next_target, widget_target].each do |target|
    unless target.source_build_phase.files_references.include?(file_ref)
      target.source_build_phase.add_file_reference(file_ref)
      puts "Added #{filename} to #{target.name}"
    end
  end
end

project.save
puts "Project saved successfully"
