// SPDX-FileCopyrightText: 2026 ZGMFX01A
// SPDX-License-Identifier: LicenseRef-Wireless-Device-Battery-Monitor
// See LICENSE in the repository root for the full terms.

use super::{skin::*, *};
use crate::history::{DAY, Record, Recorder, Sample, WEEK};
use std::{cell::RefCell, collections::BTreeMap, rc::Rc};

struct Series {
    name: DeviceLabel,
    points: Vec<Sample>,
}
#[derive(Default)]
struct Data {
    devices: BTreeMap<String, Series>,
    recorder: Recorder,
    status: Option<&'static str>,
}
impl Data {
    fn series(&mut self, id: String, name: DeviceLabel) -> &mut Series {
        match self.devices.entry(id) {
            std::collections::btree_map::Entry::Vacant(e) => e.insert(Series {
                name,
                points: Vec::new(),
            }),
            std::collections::btree_map::Entry::Occupied(e) => {
                let series = e.into_mut();
                series.name = name;
                series
            }
        }
    }
    fn add(&mut self, records: Vec<Record>) {
        for Record(id, name, sample) in records {
            self.series(id, name).points.push(sample);
        }
    }
}
#[derive(Clone)]
pub(super) struct Chart {
    data: Rc<RefCell<Data>>,
    span: u64,
    selected: Option<String>,
}
fn now() -> u64 {
    chrono::Local::now().timestamp() as u64
}
fn label(time: u64, format: &str) -> String {
    chrono::DateTime::from_timestamp(time as i64, 0)
        .unwrap()
        .with_timezone(&chrono::Local)
        .format(format)
        .to_string()
}
impl Chart {
    pub(super) fn observe(&self, st: &State) {
        let mut data = self.data.borrow_mut();
        for bt in [false, true] {
            let batch = data.recorder.collect(st, bt);
            data.add(batch);
        }
        for row in &st.rows {
            data.series(row.device.id.clone(), st.row_label(row));
        }
        let start = now() - u64::from(st.prefs.history_days) * DAY;
        for s in data.devices.values_mut() {
            let expired = s.points.partition_point(|v| v.time < start);
            s.points.drain(..expired);
        }
    }
}
// Short plateaus are often just integer rounding. Keep the end points of
// long holds, charge transitions and gaps, and simplify only within each run.
fn curve(points: &[Sample], span: u64) -> Vec<Sample> {
    let mut out = Vec::new();
    let mut start = 0;
    while start < points.len() {
        let first = points[start];
        let mut end = start;
        while end + 1 < points.len() {
            let next = points[end + 1];
            if next.gap || next.charge != first.charge || next.pct != first.pct {
                break;
            }
            end += 1;
        }
        out.push(first);
        if end > start
            && (points[end].time - first.time >= span / 20
                || end + 1 == points.len()
                || points[end + 1].gap
                || points[end + 1].charge != first.charge
                || points[end + 1].pct.abs_diff(first.pct) > 1)
        {
            out.push(points[end]);
        }
        start = end + 1;
    }
    out
}

// Harmonic-mean tangents keep each cubic inside its two readings.
// A flat run or a reversal has zero slope at the shared knot.
fn controls(points: &[Sample], i: usize) -> (f32, f32) {
    let a = points[i - 1];
    let b = points[i];
    let slope = |l: Sample, r: Sample| (r.pct as f32 - l.pct as f32) / (r.time - l.time) as f32;
    let secant = slope(a, b);
    let tangent = |other: f32| {
        if other * secant <= 0. {
            0.
        } else {
            2. * other * secant / (other + secant)
        }
    };
    let left = if i > 1 && !a.gap && points[i - 2].charge == a.charge {
        tangent(slope(points[i - 2], a))
    } else {
        secant
    };
    let right = if i + 1 < points.len() && !points[i + 1].gap && points[i + 1].charge == b.charge {
        tangent(slope(b, points[i + 1]))
    } else {
        secant
    };
    let third = (b.time - a.time) as f32 / 3.;
    (a.pct as f32 + left * third, b.pct as f32 - right * third)
}
impl Panel {
    pub(super) fn open_history(&mut self, cx: &mut Context<Self>) {
        let chart = Chart {
            span: DAY,
            selected: None,
            data: Default::default(),
        };
        chart.observe(&self.state);
        let data = chart.data.clone();
        self.modal = Some(Dialog::History(chart));
        let end = now();
        if self.state.demo {
            for row in &self.state.rows {
                let mut devices = data.borrow_mut();
                let series = devices.devices.get_mut(&row.device.id).unwrap();
                let mouse = row.device.kind == Kind::Mouse;
                for j in 0..=168 {
                    let pct = if mouse {
                        96 - j / 7
                    } else if j < 156 {
                        63 - j / 3
                    } else {
                        11 + 2 * (j - 156)
                    };
                    series.points.push(Sample {
                        time: end - (168 - j) * 3600,
                        pct: pct as u8,
                        charge: if !mouse && j >= 156 {
                            Charge::Charging
                        } else {
                            Charge::Discharging
                        },
                        gap: j == 0,
                    });
                }
            }
        } else {
            for series in data.borrow_mut().devices.values_mut() {
                series.points.clear()
            }
            data.borrow_mut().status = Some("history.loading");
            let days = self.state.prefs.history_days;
            let task = cx
                .background_executor()
                .spawn(async move { crate::history::load(end, days) });
            cx.spawn(async move |weak, cx| {
                let result = task.await;
                let _ = weak.update(cx, |_, cx| {
                    let mut d = data.borrow_mut();
                    match result {
                        Ok(records) => {
                            let live = std::mem::take(&mut d.devices);
                            d.add(records);
                            for (id, s) in live {
                                let target = d.series(id, s.name);
                                let last = target.points.last().map_or(0, |p| p.time);
                                target
                                    .points
                                    .extend(s.points.into_iter().filter(|p| p.time > last));
                            }
                            d.status = None;
                        }
                        Err(_) => d.status = Some("history.error"),
                    }
                    cx.notify();
                });
            })
            .detach();
        }
        cx.notify();
    }

    pub(super) fn history_body(&self, chart: &Chart, k: Skin, cx: &mut Context<Self>) -> Div {
        let data = chart.data.borrow();
        let loc = locale(&self.state.prefs);
        let (date, date_time) = match loc {
            strings::Locale::Zh => ("%-m月%-d日", "%-m月%-d日 %H:%M"),
            strings::Locale::En => ("%b %-d", "%b %-d %H:%M"),
            strings::Locale::Ru => ("%d.%m", "%d.%m %H:%M"),
        };
        let end = now();
        let start = end - chart.span;
        let mut ranges = row().gap(px(3.)).p(px(3.)).bg(k.control()).rounded(px(9.));
        for (span, key) in [
            (DAY / 4, "history.6h"),
            (DAY, "history.24h"),
            (WEEK, "history.7d"),
        ] {
            ranges = ranges.child(
                action(key)
                    .flex_1()
                    .h(px(25.))
                    .rounded(px(7.))
                    .when(chart.span == span, |d| d.bg(k.selected()).shadow_sm())
                    .child(txt(
                        self.t(key),
                        12.,
                        if chart.span == span {
                            k.text()
                        } else {
                            k.sub()
                        },
                    ))
                    .on_click(cx.listener(move |s, _, _, cx| {
                        if let Some(Dialog::History(c)) = &mut s.modal {
                            c.span = span;
                            cx.notify()
                        }
                    })),
            );
        }
        let mut legend = row().flex_wrap().gap(px(5.));
        let colors = if k.dark {
            [0x34d399, 0x60a5fa, 0xfbbf24, 0xc4b5fd, 0xfb7185, 0x22d3ee]
        } else {
            [0x059669, 0x2563eb, 0xc46a09, 0x8951cf, 0xdb4265, 0x098299]
        };
        let mut changes = Vec::new();
        let mut lines = Vec::new();
        for (i, item) in std::iter::once(None)
            .chain(data.devices.iter().map(Some))
            .enumerate()
        {
            let key = item.map(|(id, _)| id.clone());
            let selected = chart.selected == key;
            let mut chip = action(format!("series-{i}"))
                .gap(px(5.))
                .max_w_full()
                .h(px(26.))
                .px(px(8.))
                .rounded(px(7.))
                .when(selected, |d| d.bg(k.control()))
                .hover(move |d| d.bg(k.selected()));
            if let Some((_, series)) = item {
                let name = series.name.display(loc);
                let color = colors[(i - 1) % colors.len()];
                let points = &series.points[series.points.partition_point(|p| p.time < start)..];
                chip = chip
                    .child(dot(7., color))
                    .child(txt(name.clone(), 12., k.text()).min_w_0().truncate());
                if let Some(last) = points.last() {
                    chip = chip.child(txt(format!("{}%", last.pct), 12., k.sub()).flex_none());
                    if selected || chart.selected.is_none() {
                        lines.push((color, curve(points, chart.span)));
                        changes.extend(
                            points
                                .windows(2)
                                .rev()
                                .filter(|p| {
                                    !p[1].gap
                                        && (p[0].pct != p[1].pct || p[0].charge != p[1].charge)
                                })
                                .take(50)
                                .map(|p| {
                                    (
                                        p[1].time,
                                        color,
                                        name.clone(),
                                        p[1],
                                        p[1].pct as i16 - p[0].pct as i16,
                                    )
                                }),
                        );
                    }
                }
            } else {
                chip = chip.child(txt(self.t("history.all"), 12., k.sub()))
            }
            legend = legend.child(chip.on_click(cx.listener(move |s, _, _, cx| {
                if let Some(Dialog::History(c)) = &mut s.modal {
                    c.selected = key.clone();
                    cx.notify()
                }
            })));
        }
        let mut body = col()
            .w_full()
            .flex_none()
            .gap(px(9.))
            .child(ranges)
            .child(legend);
        if lines.is_empty() || data.status.is_some() {
            let key = data.status.unwrap_or(if self.state.prefs.record_history {
                "history.empty"
            } else {
                "history.off"
            });
            return body.child(row().h(px(150.)).justify_center().child(txt(
                self.t(key),
                12.,
                k.sub(),
            )));
        }
        let mut grid = col().flex_1().relative().h(px(144.)).justify_between();
        let mut axis = col().h(px(158.)).justify_between().items_end();
        for pct in [100, 75, 50, 25, 0] {
            axis = axis.child(txt(format!("{pct}%"), 10., k.dim()));
            grid = grid.child(div().w_full().h(px(1.)).bg(k.meter_rail()));
        }
        let span = chart.span;
        grid = grid.child(
            canvas(
                |_, _, _| (),
                move |bounds, _, window, _| {
                    for (color, points) in lines {
                        let pos = |p: &Sample| {
                            point(
                                bounds.origin.x
                                    + bounds.size.width * ((p.time - start) as f32 / span as f32),
                                bounds.origin.y + bounds.size.height * (1. - p.pct as f32 / 100.),
                            )
                        };
                        let mut path = PathBuilder::stroke(px(2.));
                        for (i, p) in points.iter().enumerate() {
                            let at = pos(p);
                            if i == 0 || p.gap {
                                path.move_to(at);
                            } else {
                                let prev = pos(&points[i - 1]);
                                if i % 2000 == 0 {
                                    path.move_to(prev);
                                }
                                if points[i - 1].charge != p.charge || p.pct == points[i - 1].pct {
                                    path.line_to(at);
                                } else {
                                    let (left, right) = controls(&points, i);
                                    let dx = (at.x - prev.x) / 3.;
                                    let y = |pct: f32| {
                                        bounds.origin.y + bounds.size.height * (1. - pct / 100.)
                                    };
                                    path.cubic_bezier_to(
                                        at,
                                        point(prev.x + dx, y(left)),
                                        point(at.x - dx, y(right)),
                                    );
                                }
                            }
                            if i + 1 == points.len() || points[i + 1].gap {
                                window.paint_quad(
                                    fill(
                                        Bounds::new(
                                            at - point(px(3.), px(3.)),
                                            size(px(6.), px(6.)),
                                        ),
                                        rgb(color),
                                    )
                                    .corner_radii(px(3.)),
                                );
                            }
                            if (i + 1) % 2000 == 0 || i + 1 == points.len() {
                                if let Ok(line) = path.build() {
                                    window.paint_path(line, rgb(color))
                                }
                                path = PathBuilder::stroke(px(2.));
                            }
                        }
                    }
                },
            )
            .absolute()
            .inset_0(),
        );
        let times = row()
            .ml(px(35.))
            .justify_between()
            .children((0..=4).map(|i| {
                txt(
                    label(
                        start + span * i / 4,
                        if span == WEEK { date } else { "%H:%M" },
                    ),
                    10.,
                    k.dim(),
                )
            }));
        body = body.child(
            col()
                .child(row().gap(px(8.)).pr(px(5.)).child(axis).child(grid))
                .child(times),
        );
        changes.sort_by_key(|v| std::cmp::Reverse(v.0));
        if !changes.is_empty() {
            body = body.child(
                txt(self.t("history.changes"), 12., k.sub()).font_weight(FontWeight::SEMIBOLD),
            );
        }
        for (time, color, name, sample, delta) in changes.into_iter().take(50) {
            let status = match sample.charge {
                Charge::Charging => self.t("device.charging_short"),
                Charge::Full => self.t("device.full"),
                _ => "",
            };
            body = body.child(
                row()
                    .gap(px(6.))
                    .child(txt(label(time, date_time), 11., k.dim()))
                    .child(dot(6., color))
                    .child(txt(name, 11., k.text()).flex_1().min_w_0().truncate())
                    .child(txt(status, 11., k.sub()))
                    .child(txt(format!("{}%", sample.pct), 12., k.text()))
                    .child(
                        txt(format!("{delta:+}%"), 11., k.sub())
                            .w(px(36.))
                            .text_right(),
                    ),
            );
        }
        body
    }
}

#[cfg(test)]
mod tests {
    use super::{Charge, Sample, WEEK, controls, curve};

    fn sample(hour: u64, pct: u8) -> Sample {
        Sample {
            time: hour * 3600,
            pct,
            charge: Charge::Discharging,
            gap: false,
        }
    }

    #[test]
    fn history_week_smooths_integer_steps_but_keeps_holds_and_breaks() {
        let raw: Vec<_> = (0..=168).map(|h| sample(h, 96 - (h / 7) as u8)).collect();
        let line = curve(&raw, WEEK);
        assert_eq!(line.len(), 25);
        for (i, p) in line.iter().enumerate() {
            assert_eq!(*p, raw[i * 7]);
        }
        let mut raw = vec![
            sample(0, 60),
            sample(12, 60),
            sample(13, 59),
            sample(14, 59),
            sample(15, 59),
            sample(16, 59),
            sample(17, 59),
            sample(18, 55),
        ];
        raw[4].gap = true;
        raw[6].charge = Charge::Charging;
        assert_eq!(curve(&raw, WEEK), raw);
    }

    #[test]
    fn history_controls_stay_in_range_and_flatten_at_reversals() {
        let p = [sample(0, 100), sample(1, 22), sample(7, 21), sample(8, 29)];
        for i in 1..p.len() {
            let (a, b) = controls(&p, i);
            let from = p[i - 1].pct as f32;
            let to = p[i].pct as f32;
            let range = from.min(to)..=from.max(to);
            assert!(range.contains(&a) && range.contains(&b));
        }
        assert_eq!(controls(&p, 2).1, 21.);
        assert_eq!(controls(&p, 3).0, 21.);
    }
}
