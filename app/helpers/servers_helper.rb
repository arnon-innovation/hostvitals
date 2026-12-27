module ServersHelper
  def server_state(server)
    server.state ? I18n.t(server.state, scope: :agent_problems) : "Working"
  end

  def time_ago(time)
    time_tag(time, "#{time_ago_in_words(time)} ago", title: time.in_time_zone.strftime("%Y-%m-%d %H:%M:%S %Z"))
  end
end
