class QueriesController < ApplicationController
  include LimitsLookups

  VIEWS = %w[table json zone].freeze

  before_action :set_query, only: :show
  before_action :set_owned_query, only: :destroy

  def index
    @recent = SessionHistory.recent(
      session.id.to_s, limit: params[:limit].to_i.clamp(25, 500)
    )
    # A group covering every type or server has none to go back to.
    @query = Query.new(
      type: @recent.map(&:type).find { |type| Query::TYPES.include?(type) },
      server: @recent.map(&:server).find { |server| server != 'All' }.to_s
    )
  end

  def show
    @answer = @query.answer
    @view = [params[:view], session[:query_view]].find do |view|
      VIEWS.include?(view)
    end || VIEWS.first
    session[:query_view] = @view
  end

  def create
    @query = Query.new(query_params)
    @query.session_id = ensure_session_id

    if @query.valid?
      @query.do_dns_lookup!
      @query.save

      redirect_to @query
    else
      render :index, status: :unprocessable_entity
    end
  end

  def destroy
    @query.destroy!

    redirect_to root_path
  end

  private

  def set_query
    @query = Query.find(params[:id])
  end

  def set_owned_query
    @query = Query.ungrouped.for_session(session.id.to_s).find(params[:id])
  end

  def query_params
    params.require(:query).permit(:domain, :type, :server)
  end
end
