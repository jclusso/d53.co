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

    # How the nameservers compare, or nil when there is nothing to compare.
    def consistency
      return if versions.empty?
      return :different if serials.many?
      return :problem if versions.any?(&:problem)

      versions.size == nameservers.size ? :same : :same_checked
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
