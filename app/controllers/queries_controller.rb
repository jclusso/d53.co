class QueriesController < ApplicationController
  include LimitsLookups
  include RunsTraces

  VIEWS = %w[table json zone].freeze

  before_action :set_query, only: :show
  before_action :set_owned_query, only: :destroy

  def index
    @queries = Query.for_session(session.id.to_s).order(created_at: :desc)

    @query = Query.new(@queries.first&.slice(:type, :server))
    @limit = params[:limit].to_i.clamp(25, 500)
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
    @query = Query.for_session(session.id.to_s).find(params[:id])
  end

  def requested_server
    query_params[:server]
  end

  def query_params
    params.require(:query).permit(:domain, :type, :server)
  end
end
