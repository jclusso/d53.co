# One nameserver's reply to a trace, read as where the trace goes next. Only
# records inside the zone it was asked about count, since a nameserver has no
# say over any other.
class DNSTrace::Reply
  attr_reader :response, :address, :zone, :name, :type

  def initialize(response, address:, zone:, name:, type:)
    @response = response
    @address = address
    @zone = zone
    @name = name
    @type = type
  end

  # Nil when the nameserver isn't one for this zone, or sent nothing useful.
  def result
    @result ||=
      if authoritative? && matches.any? then :answer
      elsif authoritative? && aliases.any? && !missing_target? then :alias
      elsif authoritative? && missing? then :nxdomain
      elsif referral then :referral
      elsif authoritative? && response.rcode == 'NOERROR' then :no_records
      end
  end

  def alias? = result == :alias
  def nxdomain? = result == :nxdomain
  def records = aliases + matches

  # The CNAME records leading away from the name, unless they are what the
  # lookup is for.
  def aliases
    return [] if %w[CNAME ANY].include?(type)

    @aliases ||= begin
      links = answer.select { |record| record.type == 'CNAME' }.
        index_by { |record| record.name.to_a }
      chain = []
      owner = name
      while zone.contains?(owner) && (link = links.delete(owner.to_a))
        chain << link
        owner = link.domainname
      end
      chain
    end
  end

  # Where the aliases lead, or the name itself.
  def target
    aliases.last&.domainname || name
  end

  # The zone below this one that the name belongs to. Anything else, such as
  # being sent back up, is a nameserver that doesn't know the zone.
  def referral
    @referral ||= begin
      records = response.authority.select do |record|
        record.type == 'NS' && record.name.to_a.size > zone.depth &&
          zone.contains?(record.name) &&
          name.to_a.last(record.name.to_a.size) == record.name.to_a
      end
      records.select! { |record| record.name.to_a == records.first.name.to_a }
      DNSTrace::Zone.from_referral(records, response.additional) if records.any?
    end
  end

  def next_name
    case result
    when :alias then target
    when :referral then referral.name
    end
  end

  private

  def authoritative? = response.header.aa
  def missing? = response.rcode == 'NXDOMAIN'
  def missing_target? = missing? && zone.contains?(target)
  def answer = response.answer

  def matches
    @matches ||= zone.contains?(target) ? answer.select { |record|
      record.name.to_a == target.to_a && (type == 'ANY' || record.type == type)
    } : []
  end
end
