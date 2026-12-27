module ServersHelper
  def server_state(server)
    server.problem ? I18n.t(server.problem, scope: :agent_problems) : "Working"
  end

  def time_ago(time)
    time_tag(time, "#{time_ago_in_words(time)} ago", title: time.utc.strftime("%Y-%m-%d %H:%M:%S UTC"))
  end
end
