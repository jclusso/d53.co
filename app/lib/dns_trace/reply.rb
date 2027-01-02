# One nameserver's reply to a trace, read as where the trace goes next. Only
# records for the name that was asked about count. A reply can also hold records
# for where an alias leads, but the nameserver may have no say over those.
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
      elsif authoritative? && alias_record then :alias
      elsif authoritative? && missing? then :nxdomain
      elsif referral && !denies_ds? then :referral
      elsif authoritative? && response.rcode == 'NOERROR' then :no_records
      end
  end

  def alias? = result == :alias
  def nxdomain? = result == :nxdomain
  def records = alias? ? [alias_record] : matches
  def target = alias_record&.domainname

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

  # The zone above is the one to say a zone has no DS records, and can name the
  # zone's nameservers as it does.
  def denies_ds?
    authoritative? && type == 'DS' && referral.name.to_a == name.to_a
  end

  # An alias is only followed when it isn't what the lookup is for.
  def alias_record
    return if %w[CNAME ANY].include?(type)

    @alias_record ||= answer.find { |record| record.type == 'CNAME' }
  end

  def matches
    @matches ||= answer.select { |record| type == 'ANY' || record.type == type }
  end

  def answer
    @answer ||= response.answer.select { |record| record.name.to_a == name.to_a }
  end
end
