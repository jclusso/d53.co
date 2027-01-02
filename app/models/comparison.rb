# One lookup made on every server, to see which of them agree.
# == Schema Information
#
# Table name: query_groups
#
#  id         :uuid             not null, primary key
#  domain     :string           not null
#  duration   :integer
#  kind       :string           not null
#  server     :string
#  type       :string
#  created_at :datetime         not null
#  updated_at :datetime         not null
#  session_id :string
#
# Indexes
#
#  index_query_groups_on_session_id_and_created_at  (session_id,created_at DESC)
#
class Comparison < QueryGroup
  # Active Record has a `Query` of its own, which a plain `Query` finds here.
  SERVERS = ::Query::SERVERS.keys.map(&:to_s).freeze

  validates_presence_of :type

  def self.look_up!(query)
    new(query.slice(:domain, :type, :session_id)) do |comparison|
      comparison.build_queries(
        query, SERVERS.map { |server| { server: server } }
      )
      comparison.look_up!
    end
  end

  def server = Search::ALL
  def title = "#{type} records for #{domain} from every server"

  def redirect_params
    { domain_name: domain, type: type.downcase }
  end

  # TTLs count down in each server's cache, so they aren't compared or shown.
  def answers
    @answers ||= queries.
      sort_by { |query| SERVERS.index(query.server) || 0 }.
      map { |query| ::Query::Answer.new(query, ttl: false) }
  end

  # A server that didn't answer neither agrees nor differs.
  def failures
    answers.select(&:failed?)
  end

  # Servers that gave the same answer, starting with the most common one.
  def variants
    @variants ||= answers.reject(&:failed?).group_by(&:signature).values.
      sort_by.with_index { |answers, index| [-answers.size, index] }
  end

  def variant_number(answer)
    variants.index { |answers| answers.include?(answer) }&.next
  end

  # The public API's JSON. People build on this shape, so only add to it.
  # `same_answers` leaves out the servers that didn't answer.
  def as_json(*)
    {
      domain: domain, type: type, server: server, duration: duration,
      same_answers: variants.map { |answers| answers.map(&:server) },
      answers: answers
    }.as_json
  end

  # The answer more servers gave than any other, if there is one.
  def most_common
    first, second = variants
    first if first && first.size > second.to_a.size
  end

  # Whether an answer differs from the most common one. Without one, no server
  # stands out.
  def unusual?(answer)
    most_common.present? && !answer.failed? && most_common.exclude?(answer)
  end

  # Types with long fields need the whole width of the page.
  def fits_columns?
    variants.many? && answers.flat_map(&:records).none?(&:detailed?)
  end
end
