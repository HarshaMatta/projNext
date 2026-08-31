require "xcodeproj"

project = Xcodeproj::Project.open("Next.xcodeproj")
package = project.root_object.package_references.find do |reference|
  reference.is_a?(Xcodeproj::Project::Object::XCLocalSwiftPackageReference) &&
    reference.relative_path == "NextCore"
end

unless package
  package = project.new(Xcodeproj::Project::Object::XCLocalSwiftPackageReference)
  package.relative_path = "NextCore"
  project.root_object.package_references << package
end

%w[Next nextWidgetExtension].each do |target_name|
  target = project.targets.find { |candidate| candidate.name == target_name }
  abort("Missing target #{target_name}") unless target

  dependency = target.package_product_dependencies.find { |candidate| candidate.product_name == "NextCore" }
  unless dependency
    dependency = project.new(Xcodeproj::Project::Object::XCSwiftPackageProductDependency)
    dependency.package = package
    dependency.product_name = "NextCore"
    target.package_product_dependencies << dependency
  end

  unless target.frameworks_build_phase.files.any? { |build_file| build_file.product_ref == dependency }
    build_file = project.new(Xcodeproj::Project::Object::PBXBuildFile)
    build_file.product_ref = dependency
    target.frameworks_build_phase.files << build_file
  end
end

project.save
