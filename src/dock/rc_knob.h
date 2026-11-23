/* Recur dock — custom-painted controls: an arc knob, a toggle switch and a colour swatch.
 * Plain Qt (no OBS, no Q_OBJECT): callbacks are std::function, behaviour is overridden virtuals.
 * setValue()/setChecked()/setColor() never call onChange; only the user's hand does. */
#pragma once

#include <QtCore/QElapsedTimer>
#include <QtCore/QPointer>
#include <QtGui/QColor>
#include <QtWidgets/QWidget>

#include <functional>

/* What every dock control shares: a label under the face, an accent colour, a dimmed look, and "busy"
 * (the hand is on it, or was a moment ago) so a state poll does not fight the user. */
class RcControl : public QWidget {
public:
	explicit RcControl(QWidget *parent = nullptr);

	void setLabel(const QString &label);
	QString label() const { return m_label; }
	void setAccent(const QColor &c);
	void setDimmed(bool dimmed);
	bool dimmed() const { return m_dimmed; }
	/* true while pressed, or for a short while after the user changed it */
	bool busy() const;

	QSize sizeHint() const override;
	QSize minimumSizeHint() const override { return sizeHint(); }

	static constexpr int kWidth = 54;
	static constexpr int kHeight = 74; /* the least height: room for two label lines */
	static constexpr int kFace = 42; /* the dial's diameter; the face sits in a kFace-tall box at the top */

protected:
	void enterEvent(QEnterEvent *e) override;
	void leaveEvent(QEvent *e) override;
	/* marks a user change (busy, value text) */
	void touched();
	/* the accent, greyed when dimmed */
	QColor accent() const;
	/* the label (or `alt` instead, brighter) under the face */
	void paintLabel(QPainter &p, const QString &alt = QString()) const;
	QRectF faceRect() const;
	bool showingValue() const;

	/* the label laid out for the width: a name of up to 2 lines (10 px, else 9 px) and a trailing
	 * "(explanation)" as up to 4 smaller, dimmer lines; the control grows to fit */
	struct LabelLines {
		QStringList main, sub;
		int mainPx = 10;
		int mainStretch = 100; /* a long single word is set condensed */
	};
	static LabelLines layoutLabel(const QString &label, const QFont &base, int width);
	static int labelHeight(const LabelLines &l, const QFont &base);
	LabelLines m_lines;

	QString m_label;
	QColor m_accent{0x2e, 0xe6, 0xd6};
	bool m_dimmed = false;
	bool m_pressed = false;
	bool m_hover = false;
	QElapsedTimer m_lastUser;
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

	std::function<void(double)> onChange;

	/* pixels of vertical drag across the whole range (Shift: 10x that) */
	static constexpr int kDragSpan = 200;

protected:
	void paintEvent(QPaintEvent *e) override;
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
	double m_dragAcc = 0;
	double m_lastY = 0;
	double m_wheelAcc = 0;
};

class RcSwitch : public RcControl {
public:
	explicit RcSwitch(QWidget *parent = nullptr);

	void setChecked(bool on);
	bool isChecked() const { return m_on; }
	void setDefault(bool on) { m_def = on; }

	std::function<void(bool)> onChange;

protected:
	void paintEvent(QPaintEvent *e) override;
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
	void paintEvent(QPaintEvent *e) override;
	void mouseReleaseEvent(QMouseEvent *e) override;
	void mouseDoubleClickEvent(QMouseEvent *e) override;

private:
	void setFromUser(const QColor &c);
	void openPicker();
	QColor m_color{Qt::white}, m_def{Qt::white};
	QPointer<QColorDialog> m_dialog;
};
