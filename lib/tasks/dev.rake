# frozen_string_literal: true

# Development servers left running are the usual cause of "A server is already
# running (pid: …)": bin/dev exits, but a puma started earlier still holds the
# port and the pidfile. So restarting starts by stopping, properly.
module DevTasks
  module_function

  def port = ENV.fetch("PORT", "3000")
  def pidfile = Rails.root.join("tmp/pids/server.pid")
  # Anything holding the port, whatever started it.
  def port_pids
    `lsof -ti tcp:#{port} 2>/dev/null`.split.map(&:to_i)
  end

  def pidfile_pid
    pidfile.exist? ? pidfile.read.to_i : 0
  end

  # bin/dev spawns foreman, which spawns puma and the Tailwind watcher. Killing
  # puma alone leaves the other two behind, so find the processes whose working
  # directory is THIS app — never another checkout's.
  def bin_dev_pids
    %w[foreman tailwindcss].flat_map do |name|
      `pgrep -f #{name} 2>/dev/null`.split.map(&:to_i).select { |pid| runs_in_this_app?(pid) }
    end
  end

  def runs_in_this_app?(pid)
    return false if pid == Process.pid

    cwd = `lsof -a -p #{pid} -d cwd -Fn 2>/dev/null`.lines.grep(/\An/).first.to_s.delete_prefix("n").strip
    cwd == Rails.root.to_s
  rescue StandardError
    false
  end

  # TERM first so Puma can finish the request it is on, then KILL if it ignores
  # us. Returns true when the process is gone.
  def terminate(pid)
    return false if pid.nil? || pid <= 0 || pid == Process.pid
    return false unless process_alive?(pid)

    Process.kill("TERM", pid)
    deadline = Time.now + 8
    sleep 0.2 while process_alive?(pid) && Time.now < deadline
    return true unless process_alive?(pid)

    Process.kill("KILL", pid)
    sleep 0.2
    !process_alive?(pid)
  rescue Errno::ESRCH
    true # already gone
  rescue Errno::EPERM
    false
  end

  def process_alive?(pid)
    Process.kill(0, pid)
    true
  rescue Errno::ESRCH
    false
  rescue Errno::EPERM
    true
  end

  def stop!
    pids = [ pidfile_pid, *port_pids, *bin_dev_pids ].uniq.reject(&:zero?)
    if pids.empty?
      puts "No development server is running on port #{port}."
    else
      pids.each { |pid| puts terminate(pid) ? "  stopped #{pid}" : "  could not stop #{pid}" }
    end

    # A pidfile with nothing behind it is what blocks the next bin/dev.
    FileUtils.rm_f(pidfile)

    deadline = Time.now + 10
    sleep 0.2 while port_pids.any? && Time.now < deadline
    puts "Port #{port} is free." if port_pids.empty?
    puts "Port #{port} is still held by #{port_pids.join(', ')}." if port_pids.any?
  end
end

namespace :dev do
  desc "Stop this app's development servers (puma, bin/dev, asset watcher)"
  task :stop do
    DevTasks.stop!
  end

  desc "Clean assets and restart development"
  task restart: :stop do
    puts "🧹 Cleaning precompiled assets..."
    system("rails assets:clobber")
    puts "🚀 Starting development server..."
    exec("bin/dev")
  end
end
