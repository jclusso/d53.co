# Answers a lookup the way a resolver does, by starting at the root and asking
# each zone's own nameservers, so nothing comes from a cache. Keeps every step
# it took. The nameservers belong to strangers and can answer anything, or not
# at all, so the whole trace has limits and ends with whatever it found.
class DNSTrace < DNSLookup
  # Ends the trace early, with the reason to show.
  class Stopped < StandardError
    attr_reader :reason

    def initialize(reason)
      @reason = reason
      super("The trace stopped: #{reason}")
    end
  end

  # Another trace is running, and this one wasn't started.
  class Busy < StandardError; end

  # A trace can hold a web thread for seconds, and there are only a few in each
  # process, so traces run one at a time and never wait.
  RUNNING = Mutex.new

  MAX_STEPS = 20
  MAX_ALIASES = 10
  # Addresses to try before giving up on a zone.
  MAX_ATTEMPTS = 4
  # Nameservers without a known address to find the address of, per zone.
  MAX_UNRESOLVED = 3
  # Nameservers to compare zone versions between.
  MAX_COMPARED = 8
  # Addresses to try for each of those.
  MAX_COMPARE_ATTEMPTS = 2

  def initialize
    super(nil)
  end

  def run(...)
    raise Busy unless RUNNING.try_lock

    begin
      run_trace(...)
    ensure
      RUNNING.unlock
    end
  end

  private

  def run_trace(domain, type)
    start_time = Time.monotonic_now
    @type = type
    @client = Client.new
    @zones = [Zone.root]
    @steps = []
    @replies = []
    domain = IPAddr.new(domain).reverse if type == 'PTR' && is_ip?(domain)

    begin
      status = trace(Dnsruby::Name.create(domain))
    rescue Stopped => e
      status = 'INCOMPLETE'
      stopped = e.reason
    end
    compare_versions

    {
      json: {
        status: status,
        stopped: stopped,
        from: @replies.last&.address,
        answer: answer,
        trace: @steps.map { |step| step.compact_blank }
      }.compact,
      zone: @replies.map { |reply| to_text(reply.response) }.join("\n").presence
    }.compact
  ensure
    @duration = (Time.monotonic_now - start_time) * 1000
  end

  # Aliases can point anywhere, so each one starts again from the closest zone
  # already found.
  def trace(name)
    names = []

    loop do
      names << name.to_a
      reply = descend(name)
      @replies << reply
      raise Stopped, :too_many_aliases if alias_count > MAX_ALIASES
      return reply.nxdomain? ? 'NXDOMAIN' : 'NOERROR' unless reply.alias?

      name = reply.target
      raise Stopped, :alias_loop if names.include?(name.to_a)
    end
  end

  # Each referral has to lead further down, so this always ends.
  def descend(name)
    zone = closest_zone(name)
    while (reply = ask(zone, name)).result == :referral
      @zones << (zone = reply.referral)
    end
    reply
  end

  # DS records describe a zone but live in the one above it.
  def closest_zone(name)
    candidates = @zones.select do |zone|
      zone.contains?(name) && !(@type == 'DS' && zone.name.to_a == name.to_a)
    end
    candidates.max_by(&:depth) || @zones.first # nothing is above the root
  end

  def alias_count
    @replies.count(&:alias?)
  end

  def ask(zone, name)
    raise Stopped, :too_many_steps if @steps.size >= MAX_STEPS

    step = {
      name: name_or_root(name), zone: name_or_root(zone.name),
      nameservers: zone.nameservers.map(&:to_s), failures: []
    }
    @steps << step

    each_address(zone.nameservers) do |nameserver, address|
      reply = attempt(step, zone, name, nameserver, address)
      return reply if reply

      break if step[:failures].size >= MAX_ATTEMPTS
    end
    raise Stopped, :no_answer
  end

  def attempt(step, zone, name, nameserver, address)
    start_time = Time.monotonic_now
    response = @client.ask(address, name, @type)
    reply = Reply.new(response, address:, zone:, name:, type: @type)
    raise Client::Failure, :not_authoritative unless reply.result

    step.merge!(
      server: nameserver.to_s, address: address, result: reply.result,
      target: reply.next_name&.then { |next_name| name_or_root(next_name) },
      duration: ((Time.monotonic_now - start_time) * 1000).to_i
    )
    reply
  rescue Client::Failure => e
    step[:failures] << {
      server: nameserver.to_s, address: address, problem: e.reason
    }.compact
    nil
  end

  # Addresses that came with the referral go first, then the ones that take a
  # lookup to find. IPv6 comes second because it isn't available everywhere. A
  # nameserver whose address can't be found is passed on without one.
  def each_address(nameservers, &)
    known, unknown = nameservers.partition { |nameserver| nameserver.addresses.any? }
    in_turn(known).each(&)

    unknown = unknown.first(MAX_UNRESOLVED)
    found = []
    spares = []
    %w[A AAAA].each do |type|
      unknown.each do |nameserver|
        address, *others = @client.resolve(nameserver.name, type)
        next unless address

        found << nameserver
        others.each { |other| spares << [nameserver, other] }
        yield nameserver, address
      end
    end
    spares.each(&)
    (unknown - found).each { |nameserver| yield nameserver, nil }
  end

  # Alternates between IPv4 and IPv6, and between servers, so one that is down
  # or can't be reached doesn't use up every attempt.
  def in_turn(nameservers)
    ipv4 = one_per_server(nameservers) { |address| address.exclude?(':') }
    ipv6 = one_per_server(nameservers.rotate) { |address| address.include?(':') }

    Array.new([ipv4.size, ipv6.size].max) { |i| [ipv4[i], ipv6[i]] }.
      flatten(1).compact
  end

  # Every server's first address that the block accepts, then every second one.
  def one_per_server(nameservers, &)
    nameservers.flat_map { |nameserver|
      nameserver.addresses.select(&).map.with_index { |address, i| [i, nameserver, address] }
    }.group_by(&:first).sort.flat_map { |_, addresses| addresses.map { |_, *pair| pair } }
  end

  def answer
    return if @replies.all? { |reply| reply.records.empty? }

    format_answer(@replies.flat_map(&:records))
  end

  # Asks the domain's nameservers, all at once, which version of the zone they
  # hold. Different versions can give different answers. Top-level domains
  # change too often for it to mean anything there.
  def compare_versions
    zone = @replies.first&.zone
    return if zone.nil? || zone.depth < 2 || !zone.nameservers.many?

    answered = @steps.find { |step| [nil, :referral].exclude?(step[:result]) }
    answered[:versions] = zone.nameservers.first(MAX_COMPARED).
      map { |nameserver| Thread.new { version_from(nameserver, zone) } }.
      filter_map(&:value)
  end

  # Nothing is said about a nameserver that there was no way or time to ask.
  def version_from(nameserver, zone)
    problems = []
    each_address([nameserver]) do |_, address|
      return { server: nameserver.to_s, serial: serial_from(address, zone) }
    rescue Client::Failure => e
      problems << e.reason
      break if problems.size >= MAX_COMPARE_ATTEMPTS
    end

    problem = (problems - [:unreachable]).first
    { server: nameserver.to_s, problem: problem } if problem
  rescue Stopped
    nil
  end

  def serial_from(address, zone)
    response = @client.ask(address, zone.name, 'SOA')
    reply = Reply.new(response, address:, zone:, name: zone.name, type: 'SOA')
    raise Client::Failure, :not_authoritative unless reply.result == :answer

    reply.records.first.serial
  end
end
