require 'json'
require 'yaml'

manifest = YAML.safe_load(File.read(File.expand_path('../parity.yml', __dir__)))
expected = manifest.fetch('required_ios_tests')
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
missing = expected - passed
failures = tests.reject { |node| node['result'] == 'Passed' }
abort "Missing required iOS coverage: #{missing.join(', ')}" unless missing.empty?
abort "Unexpected results: #{failures.map { |node| node.fetch('name') }.join(', ')}" unless failures.empty?
puts "Verified #{tests.size} passing iOS tests, including all required flows."
