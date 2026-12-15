require 'json'
require 'yaml'

manifest = YAML.safe_load(File.read(File.expand_path('../parity.yml', __dir__)))
features = manifest.fetch('features').except('administration')
expected = features.transform_values { |feature| feature.fetch('required_ios_tests') }
report = JSON.parse($stdin.read)

def test_nodes(nodes)
  nodes.flat_map do |node|
    if node['nodeType'] == 'Test Case'
      [ node ]
    else
      test_nodes(node.fetch('children', []))
    end
  end
end

tests = test_nodes(report.fetch('testNodes'))
passed = tests.select { |node| node['result'] == 'Passed' }.map { |node| node.fetch('nodeIdentifier') }
missing = expected.flat_map do |feature, required|
  abort "No required iOS tests for #{feature}" if required.empty?

  (required - passed).map { |name| "#{feature} (#{name})" }
end
unmapped = passed - expected.values.flatten
failures = tests.reject { |node| node['result'] == 'Passed' }
abort "Missing required iOS coverage: #{missing.join(', ')}" unless missing.empty?
abort "Unexpected results: #{failures.map { |node| node.fetch('name') }.join(', ')}" unless failures.empty?
abort "Assign new iOS tests to a feature: #{unmapped.join(', ')}" unless unmapped.empty?
puts "Verified #{tests.size} passing iOS tests, including all required flows."
