# Reads the stored steps of an authoritative lookup for display.
class Query::Trace
  Failure = Data.define(:server, :address, :problem)
  Version = Data.define(:server, :serial, :problem)

  # One zone's nameservers being asked about a name.
  class Step
    attr_reader :type

    def initialize(attributes, type:, renamed: false)
      @attributes = attributes
      @type = type
      @renamed = renamed
    end

    def name = @attributes['name']
    def zone = @attributes['zone']
    def nameservers = @attributes['nameservers']
    def server = @attributes['server']
    def address = @attributes['address']
    def duration = @attributes['duration']
    def result = @attributes['result']
    def target = @attributes['target']

    # Whether an alias led here, so the trace is now about another name.
    def renamed? = @renamed

    def failures
      (@attributes['failures'] || []).map do |failure|
        Failure.new(*failure.values_at('server', 'address', 'problem'))
      end
    end

    def versions
      @versions ||= (@attributes['versions'] || []).map do |version|
        Version.new(*version.values_at('server', 'serial', 'problem'))
      end
    end

    def serials = versions.filter_map(&:serial).uniq

    # Nameservers that failed when asked for their version, leaving out the ones
    # already known to have failed.
    def version_failures
      failed = failures.map(&:server)
      versions.select(&:problem).reject { |version| failed.include?(version.server) }
    end

    # How the nameservers compare, or nil when there is nothing to compare.
    def consistency
      return if serials.empty?
      return :different if serials.many?

      versions.count(&:serial) == nameservers.size ? :same : :same_answered
    end

    # Part of the public API's JSON, so only add to it.
    def as_json(*)
      {
        name: name, zone: zone, nameservers: nameservers, server: server,
        address: address, duration: duration, result: result, target: target,
        failures: failures.map(&:to_h), versions: versions.map(&:to_h)
      }.as_json
    end
  end

  attr_reader :steps

  def initialize(steps, type:)
    names = [nil, *steps.pluck('name')]
    @steps = steps.zip(names).map.with_index do |(step, previous), index|
      renamed = index.positive? && step['name'] != previous
      Step.new(step, type: type, renamed: renamed)
    end
  end

  def last_zone = steps.last&.zone
end
