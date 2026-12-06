use ratatui::Frame;
use ratatui::layout::{Constraint, Flex, Layout, Rect};
use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use ratatui::widgets::{Block, BorderType, Clear, Paragraph, Wrap};

use crate::data::{Phase, Project, Ticket};
use crate::session::DriverState;
use crate::theme::{BG, BORDER, DIM, FOAM, FOCUS, GOLD, HEADER, IRIS, LOVE, MUTED, PANEL, SELECTED, SUBTLE, TEXT};
use crate::{App, VIEWS};

fn s() -> Style {
    Style::new()
}

fn phase_color(t: &Ticket) -> Color {
    if t.stalled && t.phase != Phase::Merged {
        return LOVE;
    }
    match t.phase {
        Phase::OwnerMerge | Phase::NeedHuman => LOVE,
        Phase::Merged => FOAM,
        Phase::Review(_) | Phase::Respond(_) => GOLD,
        Phase::Approved => IRIS,
        Phase::Implementing => TEXT,
        Phase::Other(_) => SUBTLE,
    }
}

pub fn draw(f: &mut Frame, app: &mut App) {
    f.render_widget(Block::new().style(s().bg(BG).fg(TEXT)), f.area());
    let rows = bottom_rows(app, f.area().width);
    let [top, main, bottom] = Layout::vertical([Constraint::Length(1), Constraint::Min(0), Constraint::Length(rows)]).areas(f.area());
    draw_top(f, app, top);
    if app.projects.is_empty() {
        let text = "No ticket loop has run on this machine yet: no <name>-loop folder with a loop.log was found. Start a loop, or point --state-root at the folder that holds them.";
        f.render_widget(Paragraph::new(text).style(s().fg(DIM)).wrap(Wrap { trim: true }), main.inner(ratatui::layout::Margin::new(2, 1)));
    } else {
        match app.view {
            0 => draw_overview(f, app, main),
            1 => draw_tickets(f, app, main),
            2 => draw_log(f, app, main),
            _ => draw_config(f, app, main),
        }
    }
    draw_bottom(f, app, bottom);
    if app.help {
        draw_help(f);
    }
}

fn pane(f: &mut Frame, area: Rect, title: &str, right: &str) -> Rect {
    let [head, body] = Layout::vertical([Constraint::Length(1), Constraint::Min(0)]).areas(area);
    f.render_widget(Paragraph::new(Line::from(vec![Span::styled(" ⠿ ", s().fg(FOCUS)), Span::styled(title.to_string(), s().fg(TEXT).add_modifier(Modifier::BOLD))])).style(s().bg(HEADER)), head);
    let room = (area.width as usize).saturating_sub(title.chars().count() + 6);
    let count = right.chars().count();
    let right = if count > room { format!("…{}", right.chars().skip(count + 1 - room.max(1)).collect::<String>()) } else { right.to_string() };
    f.render_widget(Paragraph::new(Line::styled(format!("{right} "), s().fg(DIM))).right_aligned(), head);
    body
}

fn split(f: &mut Frame, area: Rect, left: u16) -> [Rect; 2] {
    let [l, sep, r] = Layout::horizontal([Constraint::Percentage(left), Constraint::Length(1), Constraint::Min(0)]).areas(area);
    let bars: Vec<Line> = (0..sep.height).map(|_| Line::styled("│", s().fg(BORDER))).collect();
    f.render_widget(Paragraph::new(bars), sep);
    [l, r]
}

fn draw_top(f: &mut Frame, app: &App, area: Rect) {
    let mut spans = vec![Span::styled(" foreman ", s().fg(BG).bg(FOCUS).add_modifier(Modifier::BOLD)), Span::raw(" ")];
    for (i, p) in app.projects.iter().enumerate() {
        let waiting = p.tickets.iter().filter(|t| t.needs_owner() && !crate::settled(app.pr_state.get(&p.name), t)).count();
        let busy = app.asking.get(&p.name).is_some_and(|n| *n > 0);
        let label = if busy { format!(" {} … ", p.name) } else if waiting > 0 { format!(" {} ●{} ", p.name, waiting) } else { format!(" {} ", p.name) };
        let style = if i == app.project { s().fg(TEXT).bg(SELECTED).add_modifier(Modifier::BOLD) } else { s().fg(DIM) };
        spans.push(Span::styled(label, style));
    }
    f.render_widget(Paragraph::new(Line::from(spans)).style(s().bg(PANEL)), area);
}

fn bottom_rows(app: &App, width: u16) -> u16 {
    if app.pending_stop || app.message.is_empty() || width == 0 {
        return 1;
    }
    let need = app.message.chars().count() + 2;
    need.div_ceil(width as usize).clamp(1, 3) as u16
}

fn draw_bottom(f: &mut Frame, app: &App, area: Rect) {
    let tab = |i: usize| {
        let style = if i == app.view { s().fg(BG).bg(FOCUS).add_modifier(Modifier::BOLD) } else { s().fg(DIM) };
        Span::styled(format!(" {} {} ", i + 1, VIEWS[i]), style)
    };
    let all: Vec<Span> = (0..VIEWS.len()).map(tab).collect();
    let (hint, color) = if app.pending_stop {
        (format!("  stop the loop of {}? y/n", app.current().map(|p| p.name.clone()).unwrap_or_default()), LOVE)
    } else if app.message.is_empty() {
        ("  h/l view · j/k move · tab project · S start · X stop · r read again · ? keys · q quit".to_string(), MUTED)
    } else {
        (format!("  {}", app.message), GOLD)
    };
    let width = area.width as usize;
    let need = hint.chars().count();
    let wide: usize = all.iter().map(|t| t.content.chars().count()).sum();
    let mut spans = if color == MUTED || wide + need <= width {
        all
    } else if VIEWS[app.view].chars().count() + 4 + need <= width {
        vec![tab(app.view)]
    } else {
        let text: Vec<char> = hint.chars().collect();
        let lines: Vec<Line> = text.chunks(width.max(1)).map(|c| Line::styled(c.iter().collect::<String>(), s().fg(color))).collect();
        f.render_widget(Paragraph::new(lines).style(s().bg(PANEL)), area);
        return;
    };
    spans.push(Span::styled(hint, s().fg(color)));
    f.render_widget(Paragraph::new(Line::from(spans)).style(s().bg(PANEL)), area);
}

fn ticket_line(t: &Ticket, github: Option<&str>, selected: bool, width: u16) -> Line<'static> {
    let pr = if t.pr.is_empty() { "      ".to_string() } else { format!("#{:<5}", t.pr) };
    let closed = github.is_some_and(|g| g != "merged");
    let (label, color) = match github {
        Some(g) if closed => (g.to_string(), DIM),
        Some(g) => (g.to_string(), FOAM),
        None => (t.phase.label(), phase_color(t)),
    };
    let mut spans = vec![
        Span::styled(format!(" {:<8}", t.id), if closed { s().fg(DIM) } else { s().fg(TEXT).add_modifier(Modifier::BOLD) }),
        Span::styled(format!("{pr} "), s().fg(DIM)),
        Span::styled(format!("{label:<22}"), s().fg(color)),
        Span::styled(format!("{} ", t.last), s().fg(MUTED)),
    ];
    let note = if github.is_some() {
        t.branch.clone()
    } else if t.stalled && t.phase != Phase::Merged {
        format!("stalled: {}", t.why)
    } else if !t.why.is_empty() {
        t.why.clone()
    } else {
        t.branch.clone()
    };
    let room = (width as usize).saturating_sub(50);
    spans.push(Span::styled(note.chars().take(room).collect::<String>(), s().fg(SUBTLE)));
    let line = Line::from(spans);
    if selected { line.style(s().bg(SELECTED)) } else { line }
}

fn driver_line(app: &App, p: &Project) -> Line<'static> {
    let line = |mark: &'static str, color: Color, text: String| Line::from(vec![Span::styled(mark, s().fg(color)), Span::styled(text, s().fg(color))]);
    match app.driver_state(p) {
        DriverState::Starting => line(" ◐ ", GOLD, "orchestrator starting".into()),
        DriverState::Ours(pid) => line(" ● ", FOAM, format!("orchestrator open, driver pid {pid}")),
        DriverState::Other(pid) => line(" ● ", FOAM, format!("driver running (pid {pid})")),
        DriverState::OpenNoDriver => line(" ○ ", GOLD, "orchestrator open, no driver yet".into()),
        DriverState::OpenDriverEnded => line(" ○ ", DIM, "orchestrator open, driver ended".into()),
        DriverState::OrchestratorExited => line(" ○ ", DIM, "orchestrator ended, tab left open".into()),
        DriverState::OpenUnconfirmed => line(" ? ", GOLD, "orchestrator unconfirmed: no reply".into()),
        DriverState::Ended => line(" ○ ", DIM, "driver ended: LOOP DONE".into()),
        DriverState::NoDriver => line(" ○ ", GOLD, "no driver running for this repo".into()),
        DriverState::Unknown => line(" ? ", DIM, "repo not found, driver not checked".into()),
    }
}

fn draw_overview(f: &mut Frame, app: &App, area: Rect) {
    let Some(p) = app.current() else { return };
    let [left, right] = split(f, area, 62);
    let waiting = app.waiting();
    let flying = app.in_flight();
    let need_h = (waiting.len() as u16 + 2).max(3).min(left.height / 2);
    let [a, b] = Layout::vertical([Constraint::Length(need_h + 1), Constraint::Min(0)]).areas(left);
    let busy = app.asking.get(&p.name).is_some_and(|n| *n > 0);
    let source = if busy { "asking GitHub, the list may shrink" } else if p.slug.is_some() { "checked against GitHub" } else { "from the log only" };
    let body = pane(f, a, &format!("Needs you ({})", waiting.len()), source);
    let mut lines: Vec<Line> = waiting.iter().enumerate().map(|(i, t)| ticket_line(t, crate::settled_as(app.pr_state.get(&p.name), t), app.row == i, body.width)).collect();
    if lines.is_empty() {
        lines.push(Line::styled(" Nothing waits on you.", s().fg(FOAM)));
    }
    f.render_widget(Paragraph::new(lines), body);
    let body = pane(f, b, &format!("In flight ({})", flying.len()), "tickets the driver holds now");
    let mut lines: Vec<Line> = flying.iter().enumerate().map(|(i, t)| ticket_line(t, crate::settled_as(app.pr_state.get(&p.name), t), app.row == waiting.len() + i, body.width)).collect();
    if lines.is_empty() {
        lines.push(Line::styled(" No ticket is in flight.", s().fg(DIM)));
    }
    f.render_widget(Paragraph::new(lines), body);

    let body = pane(f, right, &p.name, p.slug.as_deref().unwrap_or(""));
    let merged = p.tickets.iter().filter(|t| t.phase == Phase::Merged).count();
    let mut lines = vec![
        driver_line(app, p),
        Line::raw(""),
        Line::from(vec![Span::styled(format!(" {merged}"), s().fg(FOAM).add_modifier(Modifier::BOLD)), Span::styled(" merged in this log   ", s().fg(DIM)), Span::styled(format!("{}", p.tickets.len()), s().fg(TEXT).add_modifier(Modifier::BOLD)), Span::styled(" tickets seen", s().fg(DIM))]),
        Line::raw(""),
        Line::styled(" Last lines of the log", s().fg(SUBTLE)),
    ];
    let room = (body.height as usize).saturating_sub(lines.len());
    for l in p.log.iter().rev().take(room).rev() {
        lines.push(log_line(l));
    }
    f.render_widget(Paragraph::new(lines), body);
}

fn draw_tickets(f: &mut Frame, app: &App, area: Rect) {
    let Some(p) = app.current() else { return };
    let [left, right] = split(f, area, 58);
    let body = pane(f, left, &format!("Tickets ({})", p.tickets.len()), "newest last");
    let top = app.row.saturating_sub((body.height as usize).saturating_sub(1));
    let lines: Vec<Line> = p.tickets.iter().enumerate().skip(top).take(body.height as usize).map(|(i, t)| ticket_line(t, crate::settled_as(app.pr_state.get(&p.name), t), i == app.row, body.width)).collect();
    f.render_widget(Paragraph::new(lines), body);
    let Some(t) = p.tickets.get(app.row) else { return };
    let title = if t.issue.is_empty() { t.id.clone() } else { format!("{} · issue #{}", t.id, t.issue) };
    let body = pane(f, right, &title, &t.branch);
    let lines: Vec<Line> = t.history.iter().rev().take(body.height as usize).rev().map(|l| log_line(l)).collect();
    f.render_widget(Paragraph::new(lines).wrap(Wrap { trim: false }), body);
}

fn log_line(l: &str) -> Line<'static> {
    let (time, rest) = l.split_once(' ').unwrap_or(("", l));
    let color = if rest.starts_with("OWNER MERGE") || rest.starts_with("NEED HUMAN") || rest.starts_with("STALL") {
        LOVE
    } else if rest.starts_with("MERGED") {
        FOAM
    } else if rest.starts_with("started") {
        IRIS
    } else if rest.contains("failed") || rest.contains("refused") {
        GOLD
    } else {
        TEXT
    };
    Line::from(vec![Span::styled(format!(" {time} "), s().fg(MUTED)), Span::styled(rest.to_string(), s().fg(color))])
}

fn draw_log(f: &mut Frame, app: &mut App, area: Rect) {
    let Some(p) = app.current() else { return };
    let total = p.log.len();
    let path = crate::data::for_eyes(&p.state_dir.join("loop.log"));
    let body = pane(f, area, &format!("Log ({total} lines)"), &path);
    let h = body.height as usize;
    let up = app.log_up.min(total.saturating_sub(h));
    let end = total - up;
    let lines: Vec<Line> = p.log[end.saturating_sub(h)..end].iter().map(|l| log_line(l)).collect();
    f.render_widget(Paragraph::new(lines), body);
    app.log_up = up;
}

fn draw_config(f: &mut Frame, app: &App, area: Rect) {
    let Some(p) = app.current() else { return };
    let repo = p.repo.as_ref().map(|r| crate::data::for_eyes(r)).unwrap_or_default();
    let body = pane(f, area, "Config: who runs each role", &repo);
    let mut lines = vec![Line::raw("")];
    if let Some(text) = app.config_line(p) {
        let color = if text.starts_with("The running loop reads") {
            FOAM
        } else if text.starts_with("the loop started here") {
            DIM
        } else {
            GOLD
        };
        lines.push(Line::styled(format!(" {text}"), s().fg(color)));
        lines.push(Line::raw(""));
    }
    if !p.config_note.is_empty() {
        lines.push(Line::styled(format!(" {}", p.config_note), s().fg(GOLD)));
        lines.push(Line::raw(""));
    }
    if let Some(cfg) = app.config() {
        let pick = |i: usize, line: Line<'static>| if p.editable && i == app.row { line.style(s().bg(SELECTED)) } else { line };
        let typing = |i: usize, shown: String| match &app.input {
            Some(text) if i == app.row => Span::styled(format!("{text}▏"), s().fg(FOCUS)),
            _ => Span::styled(shown, s().fg(TEXT)),
        };
        lines.push(Line::styled(format!(" {:<16}{:<12}{}", "role", "harness", "model"), s().fg(SUBTLE)));
        for (i, r) in cfg.roles.iter().enumerate() {
            let model = if r.model.is_empty() { "the harness's default".to_string() } else { r.model.clone() };
            lines.push(pick(
                i,
                Line::from(vec![
                    Span::styled(format!(" {:<16}", r.name), s().fg(TEXT).add_modifier(Modifier::BOLD)),
                    Span::styled(format!("{:<12}", r.harness), s().fg(if r.harness == "claude" { IRIS } else { FOAM })),
                    typing(i, model),
                ]),
            ));
        }
        let n = cfg.roles.len();
        lines.push(Line::raw(""));
        lines.push(Line::styled(" Claude agents", s().fg(SUBTLE)));
        lines.push(pick(n, Line::from(vec![Span::styled(format!(" {:<28}", "advisor"), s().fg(TEXT).add_modifier(Modifier::BOLD)), Span::styled(if cfg.advisor { "on" } else { "off" }, s().fg(TEXT))])));
        lines.push(pick(n + 1, Line::from(vec![Span::styled(format!(" {:<28}", "context summarized at"), s().fg(TEXT).add_modifier(Modifier::BOLD)), typing(n + 1, cfg.compact_at.clone())])));
        lines.push(Line::raw(""));
        if app.unsaved() {
            lines.push(Line::styled(" ● changes not saved", s().fg(GOLD)));
        }
        if app.input.is_some() {
            lines.push(Line::styled(" type the value · enter takes it · esc leaves it", s().fg(MUTED)));
        } else if p.editable {
            lines.push(Line::styled(" space next harness, or on and off · e type a model or a size · s save · u drop changes", s().fg(MUTED)));
            lines.push(Line::raw(""));
            if let Some(own) = p.own_config() {
                if p.config_mine {
                    lines.push(Line::styled(format!(" On screen: your own file, {}", crate::data::for_eyes(&own)), s().fg(DIM)));
                    lines.push(Line::styled(" The loop reads it only when the orchestrator is started in a shell that has:", s().fg(DIM)));
                    lines.push(Line::styled(format!("   export RUN_TICKETS_CONFIG={}", crate::data::for_shell(&own)), s().fg(TEXT)));
                    lines.push(Line::styled(" It is a copy: later changes to the repo's agents.toml do not reach it. Delete it to go back to the repo's file.", s().fg(DIM)));
                } else {
                    lines.push(Line::styled(format!(" On screen: the repo's agents.toml. A save leaves the repo alone and writes your own copy to {}", crate::data::for_eyes(&own)), s().fg(DIM)));
                }
            }
        }
    }
    f.render_widget(Paragraph::new(lines).wrap(Wrap { trim: false }), body);
}

fn draw_help(f: &mut Frame) {
    let [area] = Layout::horizontal([Constraint::Length(58)]).flex(Flex::Center).areas(f.area());
    let [area] = Layout::vertical([Constraint::Length(16)]).flex(Flex::Center).areas(area);
    f.render_widget(Clear, area);
    let rows = [
        ("1 2 3 4, h l", "Overview, Tickets, Log, Config"),
        ("tab, p", "next project"),
        ("j k, g G", "move, or scroll the log"),
        ("S, X", "start a loop, or stop one started here"),
        ("o", "open a waiting row's PR, else its issue"),
        ("r", "read the files again and ask GitHub"),
        ("space, e", "Config: change the row"),
        ("s, u", "Config: save, or drop the changes"),
        ("?", "this list"),
        ("q", "quit"),
    ];
    let mut lines = vec![Line::raw("")];
    for (k, what) in rows {
        lines.push(Line::from(vec![Span::styled(format!("  {k:<14}"), s().fg(FOCUS).add_modifier(Modifier::BOLD)), Span::styled(what, s().fg(TEXT))]));
    }
    lines.push(Line::raw(""));
    lines.push(Line::styled("  It writes one file: your own agents.toml, on save.", s().fg(DIM)));
    f.render_widget(Paragraph::new(lines).block(Block::bordered().border_type(BorderType::Rounded).border_style(s().fg(BORDER)).title(" Keys ").style(s().bg(PANEL))), area);
}
