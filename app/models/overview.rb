# The common records of one domain, from one server.
# == Schema Information
#
# Table name: query_groups
#
#  id         :uuid             not null, primary key
#  domain     :string           not null
#  duration   :integer
#  kind       :string           not null
#  server     :string
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  session_id :string
#
# Indexes
#
#  index_query_groups_on_session_id_and_created_at  (session_id,created_at DESC)
#
class Overview < QueryGroup
  # DS shows whether a domain is signed. The types left out either live at other
  # names, like SRV, or are rarely used.
  TYPES = %w[A AAAA CNAME MX TXT NS SOA CAA HTTPS DS].freeze

  def self.look_up!(query)
    new(query.slice(:domain, :server, :session_id)) do |overview|
      types = query.ip_address? ? %w[PTR] : TYPES
      types.each do |type|
        overview.queries.build(
          **query.slice(:domain, :server, :session_id), type: type
        )
      end
      overview.look_up!
    end
  end

  def type = Search::ALL
  def title = "All records for #{domain}"

  def redirect_params
    { domain_name: domain, type: type.downcase, server: server.downcase }
  end

  def answers
    @answers ||= queries.sort_by { |query| TYPES.index(query.type) || 0 }.
      map(&:answer)
  end

  # The public API's JSON. People build on this shape, so only add to it.
  def as_json(*)
    {
      domain: domain, type: type, server: server, duration: duration,
      answers: answers
    }.as_json
  end

  def text_lines
    records = answers_with_records.flat_map { |answer| answer.groups.values.flatten }
    [*aliased_answer&.aliases, *records].map(&:to_line)
  end

  # Every type follows the same alias, so one answer can speak for all of them.
  def aliased_answer
    answers.find { |answer| answer.aliases.any? }
  end

  # The alias chain already shows the CNAME record.
  def answers_with_records
    answers.select do |answer|
      answer.groups.any? && !(answer.type == 'CNAME' && aliased_answer)
    end
  end

  def failures
    answers.select(&:failed?).group_by(&:state)
  end

  def empty_answers
    answers.select do |answer|
      !answer.failed? && answer.groups.empty? && answer.state != :unsupported_records
    end
  end

  def dnssec_failure
    answers.find(&:dnssec_failed?)
  end

  def nonexistent_answer
    answers.find { |answer| answer.status == 'NXDOMAIN' }
  end
end
