/* Recur dock — custom-painted controls: an arc knob, a toggle switch and a colour swatch.
 * Plain Qt (no OBS, no Q_OBJECT): callbacks are std::function, behaviour is overridden virtuals.
 * setValue()/setChecked()/setColor() never call onChange; only the user's hand does. */
#pragma once

#include <QtCore/QElapsedTimer>
#include <QtCore/QPointer>
#include <QtCore/QTimer>
#include <QtGui/QColor>
#include <QtWidgets/QWidget>

#include <functional>

/* What every dock control shares: a 32x40 logical pixel cell (a 20x20 face at (6,0), up to two Small
 * label lines from y=22, each at most kLabelW wide so neighbours never touch), drawn into a cached QImage and scaled by an integer. "busy" = the hand is on
 * it, or was a moment ago, so a state poll does not fight the user. While busy the label shows the value. */
class RcControl : public QWidget {
public:
	explicit RcControl(QWidget *parent = nullptr);

	void setLabel(const QString &label);
	QString label() const { return m_label; }
	void setAccent(const QColor &c); /* API only: the handheld screen has four greens */
	void setDimmed(bool dimmed);
	bool dimmed() const { return m_dimmed; }
	/* true while pressed, or for a short while after the user changed it */
	bool busy() const;

	void setScale(int s);
	int scale() const { return m_scale; }
	QSize sizeHint() const override;
	QSize minimumSizeHint() const override { return sizeHint(); }

	/* the lines the label is set in (at most two) */
	QStringList labelLines() const { return m_lines; }
	/* the logical cell as painted (rebuilt only when what it shows changed) */
	const QImage &cellImage() const;
	int cellBuilds() const { return m_builds; }
	/* paint events received (a test hook: an unchanged poll must not repaint a control) */
	int paints() const { return m_paints; }

	static constexpr int kCellW = 32;
	static constexpr int kCellH = 40;
	static constexpr int kLabelW = 30; /* label and value text, centred: columns 1..30 at most */

protected:
	void paintEvent(QPaintEvent *e) override;
	/* hidden mid-drag (a tab change): Qt drops the grab, so the release never comes; let go here */
	void hideEvent(QHideEvent *e) override;
	/* true while something other than the hand holds the control pressed (the swatch's open picker) */
	virtual bool holdsPress() const { return false; }
	/* marks a user change (busy, value text) */
	void touched();
	/* repaint only if the cell would look different from the one last painted (polls call this) */
	void refresh();
	bool showingValue() const;
	/* what the face shows, as a cache key, and the 20x20 sprite for it */
	virtual QString faceKey() const = 0;
	virtual QImage faceImage() const = 0;
	/* the text that replaces the label while busy */
	virtual QString valueLabel() const = 0;
	/* drawn over the finished cell (outside the face): the knob's LFO marker. Part of faceKey(). */
	virtual void decorate(QImage &) const {}

	QString m_label;
	QStringList m_lines;
	QColor m_accent{0x2e, 0xe6, 0xd6};
	bool m_dimmed = false;
	bool m_pressed = false;
	QElapsedTimer m_lastUser;
	QTimer m_fade; /* one single-shot, restarted on each touch: repaints when the value text gives way */
	int m_scale = 1;

private:
	QString cellKey(QString *valueText = nullptr) const;
	mutable QImage m_cell;
	mutable QString m_cellKey;
	mutable int m_builds = 0;
	int m_paints = 0;
};

class RcKnob : public RcControl {
public:
	explicit RcKnob(QWidget *parent = nullptr);

	void setRange(double min, double max, double step, bool isInt);
	void setValue(double v);
	void setDefault(double v) { m_def = v; }
	double value() const { return m_value; }
	double defaultValue() const { return m_def; }
	double minimum() const { return m_min; }
	double maximum() const { return m_max; }
	QString valueText() const;

	/* Routing: `marker` 0 = not routed (no tick, no marker), 1..4 = the one LFO driving it, 5 = several
	 * ('+'), 6 = only the game controller bends it (the tick, no tag), 7..10 = the one audio source driving
	 * it (LOW MID HIGH FLOW: 'L' 'M' 'H' 'F'). The face then shows a second tick
	 * (between disc and ring) at `modulated`, the value the LFOs and bends move it to. Repaints only when the
	 * tick's step or the marker changes; never calls onChange. */
	void setMod(double modulated, int marker);
	int modMarker() const { return m_marker; }
	double modValue() const { return m_mod; }
	/* the tick's face step (0..31), -1 when not routed */
	int modStep() const;
	bool isInt() const { return m_int; }
	/* the game controller's right stick bends this one: 0 no, 1 its up/down (a ↕ tag in the cell's top-right
	 * corner), 2 its left/right (↔) */
	void setPadMark(int mark);
	int padMark() const { return m_padMark; }

	std::function<void(double)> onChange;

	/* pixels of vertical drag across the whole range (Shift: 10x that) */
	static constexpr int kDragSpan = 200;

protected:
	QString faceKey() const override;
	QImage faceImage() const override;
	QString valueLabel() const override { return valueText(); }
	void decorate(QImage &cell) const override;
	void mousePressEvent(QMouseEvent *e) override;
	void mouseMoveEvent(QMouseEvent *e) override;
	void mouseReleaseEvent(QMouseEvent *e) override;
	void mouseDoubleClickEvent(QMouseEvent *e) override;
	void wheelEvent(QWheelEvent *e) override;

private:
	double snap(double v) const;
	double nudge() const;
	void setFromUser(double v);

	double m_min = 0, m_max = 1, m_step = 0, m_value = 0, m_def = 0;
	bool m_int = false;
	int m_padMark = 0;
	double m_dragAcc = 0;
	double m_lastY = 0;
	double m_wheelAcc = 0;
	double m_mod = 0;
	int m_marker = 0;
};

class RcSwitch : public RcControl {
public:
	explicit RcSwitch(QWidget *parent = nullptr);

	void setChecked(bool on);
	bool isChecked() const { return m_on; }
	void setDefault(bool on) { m_def = on; }

	std::function<void(bool)> onChange;

protected:
	QString faceKey() const override;
	QImage faceImage() const override;
	QString valueLabel() const override;
	void mousePressEvent(QMouseEvent *e) override;
	void mouseReleaseEvent(QMouseEvent *e) override;
	void mouseDoubleClickEvent(QMouseEvent *e) override;

private:
	void setFromUser(bool on);
	bool m_on = false, m_def = false;
};

class QColorDialog;

class RcSwatch : public RcControl {
public:
	explicit RcSwatch(QWidget *parent = nullptr);
	~RcSwatch() override;

	void setColor(const QColor &c);
	QColor color() const { return m_color; }
	void setDefault(const QColor &c) { m_def = c; }

	std::function<void(const QColor &)> onChange;
	/* Click opens a non-modal QColorDialog that plays the colour live (Cancel restores it). Tests set
	 * `pick` to choose synchronously instead (returns invalid on cancel). */
	std::function<QColor(const QColor &, QWidget *, const QString &)> pick;
	bool pickerOpen() const { return !m_dialog.isNull(); }

protected:
	QString faceKey() const override;
	QImage faceImage() const override;
	QString valueLabel() const override;
	bool holdsPress() const override { return pickerOpen(); }
	void mouseReleaseEvent(QMouseEvent *e) override;
	void mouseDoubleClickEvent(QMouseEvent *e) override;

private:
	void setFromUser(const QColor &c);
	void openPicker();
	QColor m_color{Qt::white}, m_def{Qt::white};
	QPointer<QColorDialog> m_dialog;
};
