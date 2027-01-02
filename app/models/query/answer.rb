# Reads a query's stored results for display. The oldest queries stored a bare
# list of records, then a hash of `status` and `answer`, and now that hash sits
# under `json` next to the `zone` text.
class Query::Answer
  attr_reader :query

  delegate :domain, :type, :server, :server_ip, to: :query

  def initialize(query, ttl: true)
    @query = query
    @ttl = ttl
    @results = query.results.is_a?(Hash) ? query.results : {}
    @json = @results['json'] || query.results
  end

  # The public API's JSON. People build on this shape, so only add to it.
  def as_json(*)
    {
      domain: domain, type: type, server: server, from: from,
      duration: query.duration, status: status,
      dnssec_failed: dnssec_failed?, answer: raw_records,
      **(trace ? { stopped: stopped, trace: trace.steps } : {})
    }.as_json
  end

  # Aliases in the order they lead, then the records in the table's order.
  def text_lines
    [*aliases, *groups.values.flatten].map(&:to_line)
  end

  def json
    JSON.pretty_generate(@json)
  end

  def zone
    @results['zone']
  end

  def status
    return if @json.is_a?(Array)

    @json['status'] == 'NOT IMPLEMENTED' ? 'NOTIMP' : @json['status']
  end

  # The address that answered. A trace only knows it once it's done.
  def from
    server_ip || (@json['from'] if trace)
  end

  # Why a trace ended early, or nil when it got an answer.
  def stopped
    @json['stopped'] if trace
  end

  # The steps an authoritative lookup took, or nil for any other.
  def trace
    steps = @json['trace'] if @json.is_a?(Hash)
    @trace ||= Query::Trace.new(steps, type: type) if steps
  end

  def records
    @records ||= begin
      owner = domain
      raw_records.map do |attributes|
        attributes = { 'type' => type, 'owner' => owner }.merge(attributes)
        attributes.delete('ttl') unless @ttl
        owner = attributes['name'] if attributes['type'] == 'CNAME'
        Query::Record.new(attributes)
      end
    end
  end

  # The CNAME records a server followed to answer a lookup for another type, in
  # the order it followed them. CNAME and ANY lookups ask for the record itself.
  def aliases
    return [] if %w[CNAME ANY].include?(type)

    @aliases ||= follow(records.select { |record| record.type == 'CNAME' })
  end

  # Where the aliases end up.
  def alias_target
    aliases.last&.target
  end

  def groups
    (records - aliases).group_by(&:type).transform_values do |group|
      group.sort_by.with_index { |record, index| [record.sort_key, index] }
    end
  end

  # What to explain to the visitor, or nil when the records speak for themselves.
  def state
    case status
    when nil, 'NOERROR'
      empty_state if groups.empty?
    when 'NXDOMAIN'
      aliases.any? ? :broken_alias : :nxdomain
    when 'SERVFAIL', 'TIMEOUT', 'NOTIMP', 'REFUSED'
      status.downcase.to_sym
    when 'INCOMPLETE'
      stopped.to_sym
    else
      :error
    end
  end

  # The server never said whether the records exist.
  def failed?
    [nil, 'NOERROR', 'NXDOMAIN'].exclude?(status)
  end

  # Equal for two servers that gave the same answer, whatever order the records
  # came in and however long each may be cached.
  def signature
    [state, status, dnssec_failed?, records.to_set(&:identity)]
  end

  # Whether the server sent types that aren't stored as records, such as RRSIG.
  # The zone text still has them and counts every record.
  def unsupported_records?
    zone.to_s[/ANSWER: (\d+)/, 1].to_i > raw_records.size
  end

  # SRV and TLSA records only exist at names like `_sip._tcp.example.com`.
  def needs_service_name?
    %w[SRV TLSA].include?(type) && !domain.start_with?('_') &&
      %i[no_records nxdomain].include?(state)
  end

  # The lookup is flagged on any SERVFAIL, but it's only a DNSSEC problem when
  # the server could answer once validation was turned off.
  def dnssec_failed?
    query.dnssec_failed? && %w[NOERROR NXDOMAIN].include?(status)
  end

  private

  # Servers usually send a chain in order but don't have to. It starts at the
  # one name no other alias points to.
  def follow(links)
    by_owner = links.index_by { |link| link.owner.downcase }
    targets = links.map { |link| link.target.downcase }
    name = (by_owner.keys - targets).first || by_owner.keys.first

    chain = []
    while (link = by_owner.delete(name))
      chain << link
      name = link.target.downcase
    end
    chain + by_owner.values
  end

  def raw_records
    (@json.is_a?(Array) ? @json : @json['answer']) || []
  end

  def empty_state
    if aliases.any?
      :alias_without_records
    elsif @json.is_a?(Hash) && @json['answer']
      :unsupported_records
    else
      status ? :no_records : :unknown
    end
  end
end
