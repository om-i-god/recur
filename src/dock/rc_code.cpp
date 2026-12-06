#include "dock/rc_code.h"

#include <QtCore/QRegularExpression>
#include <QtGui/QFontDatabase>
#include <QtGui/QKeyEvent>
#include <QtGui/QMouseEvent>
#include <QtGui/QPainter>
#include <QtGui/QSyntaxHighlighter>
#include <QtGui/QTextBlock>
#include <QtGui/QTextCharFormat>
#include <QtGui/QTextCursor>
#include <QtGui/QTextDocument>
#include <QtWidgets/QHBoxLayout>
#include <QtWidgets/QLabel>
#include <QtWidgets/QPlainTextEdit>
#include <QtWidgets/QPushButton>
#include <QtWidgets/QScrollBar>
#include <QtWidgets/QTextEdit>
#include <QtWidgets/QVBoxLayout>

namespace {

const QColor kDarkest(0x0f, 0x38, 0x0f), kDark(0x30, 0x62, 0x30), kLight(0x8b, 0xac, 0x0f), kLightest(0x9b, 0xbc, 0x0f);
const QColor kLed(0xe0, 0x30, 0x4a);
const QColor kLineBand(0x17, 0x44, 0x15), kErrorBand(0x5e, 0x15, 0x35), kCommentCol(0x6f, 0x8c, 0x0f);

/* Built-ins, hard-coded from data/patch/prelude.effect (not loaded at runtime): the engine uniforms and helpers a patch can use, and the
 * GLSL aliases the prelude #defines. */
const char *const kBuiltins[] = {
	"ViewProj", "prevTex", "genTex", "inputTex", "zoom", "rotate", "decay", "hueShift", "saturation", "inputMix",
	"brightness", "macro1", "macro2", "macro3", "macro4", "macro5", "macro6", "macro7", "macro8", "iTime", "iDelta",
	"iHuePhase", "iResolution", "iFrame", "iLevel", "iBass", "iMid", "iHigh", "iOnset", "lfo1", "lfo2", "lfo3", "lfo4",
	"iKick", "iSnare", "iHat", "iFlow", "iAudio",
	"rcAlpha", "rcAlphaThreshold", "rcAlphaSoftness", "rcHueKick", "rcSampler", "VertData", "VSDefault", "prev", "gen", "rc_input",
	"luma", "rot", "hsv2rgb", "rgb2hsv", "hue_rotate", "rc_hash", "rc_mod", "noise", "palette", "mix", "fract",
	"inversesqrt", "dFdx", "dFdy",
};
const char *const kEntryPoints[] = {"generate", "feedback", "output"};
const char *const kKeywords[] = {
	"uniform", "const", "if", "else", "for", "while", "do", "return", "struct", "in", "out", "inout", "discard",
	"break", "continue", "switch", "case", "default", "static", "sampler_state", "true", "false",
	/* types: GLSL + HLSL */
	"float", "int", "uint", "bool", "void", "half", "double", "vec2", "vec3", "vec4", "ivec2", "ivec3", "ivec4",
	"bvec2", "bvec3", "bvec4", "mat2", "mat3", "mat4", "float2", "float3", "float4", "int2", "int3", "int4",
	"float2x2", "float3x3", "float4x4", "sampler2D", "texture2d",
};

QString wordRule(const char *const *words, size_t n)
{
	QStringList l;
	for (size_t i = 0; i < n; i++)
		l << QString::fromLatin1(words[i]);
	return QStringLiteral("\\b(?:") + l.join(QLatin1Char('|')) + QStringLiteral(")\\b");
}

class Highlighter : public QSyntaxHighlighter {
public:
	explicit Highlighter(QTextDocument *doc) : QSyntaxHighlighter(doc)
	{
		auto fmt = [](const QColor &c, bool bold, bool italic = false) {
			QTextCharFormat f;
			f.setForeground(c);
			if (bold)
				f.setFontWeight(QFont::Bold);
			f.setFontItalic(italic);
			return f;
		};
		m_keyword = fmt(kLightest, true);
		m_number = fmt(kLight, false);
		m_builtin = fmt(kLight, true);
		m_entry = fmt(kLightest, true);
		m_comment = fmt(kCommentCol, false, true);
		m_annot = fmt(kLightest, true, true);
		m_kwRe.setPattern(wordRule(kKeywords, sizeof(kKeywords) / sizeof(*kKeywords)));
		m_biRe.setPattern(wordRule(kBuiltins, sizeof(kBuiltins) / sizeof(*kBuiltins)));
		m_epRe.setPattern(wordRule(kEntryPoints, sizeof(kEntryPoints) / sizeof(*kEntryPoints)));
		m_numRe.setPattern(QStringLiteral("\\b\\d+\\.?\\d*(?:[eE][+-]?\\d+)?[fFuU]?\\b|(?<![\\w.])\\.\\d+(?:[eE][+-]?\\d+)?\\b"));
		m_annRe.setPattern(QStringLiteral("@\\w+"));
	}

protected:
	void highlightBlock(const QString &text) override
	{
		apply(m_kwRe, text, m_keyword, 0, text.size());
		apply(m_biRe, text, m_builtin, 0, text.size());
		apply(m_epRe, text, m_entry, 0, text.size());
		apply(m_numRe, text, m_number, 0, text.size());

		/* comments override everything; annotations are re-marked inside them */
		int pos = 0;
		int state = previousBlockState() == 1 ? 1 : 0;
		while (pos < text.size()) {
			int start = pos, end;
			if (state == 1) {
				int close = text.indexOf(QStringLiteral("*/"), pos);
				end = close < 0 ? text.size() : close + 2;
				state = close < 0 ? 1 : 0;
			} else {
				int line = text.indexOf(QStringLiteral("//"), pos);
				int block = text.indexOf(QStringLiteral("/*"), pos);
				if (line < 0 && block < 0)
					break;
				if (line >= 0 && (block < 0 || line < block)) {
					start = line;
					end = text.size();
				} else {
					start = block;
					int close = text.indexOf(QStringLiteral("*/"), block + 2);
					end = close < 0 ? text.size() : close + 2;
					state = close < 0 ? 1 : 0;
				}
			}
			setFormat(start, end - start, m_comment);
			apply(m_annRe, text, m_annot, start, end);
			pos = end;
		}
		setCurrentBlockState(state);
	}

private:
	void apply(const QRegularExpression &re, const QString &text, const QTextCharFormat &f, int from, int to)
	{
		QRegularExpressionMatchIterator it = re.globalMatch(text, from);
		while (it.hasNext()) {
			QRegularExpressionMatch m = it.next();
			if (m.capturedStart() >= to)
				break;
			setFormat(m.capturedStart(), m.capturedLength(), f);
		}
	}

	QTextCharFormat m_keyword, m_number, m_builtin, m_entry, m_comment, m_annot;
	QRegularExpression m_kwRe, m_biRe, m_epRe, m_numRe, m_annRe;
};

class CodeEdit;

/* the line-number column, painted by its editor */
class Gutter : public QWidget {
public:
	explicit Gutter(CodeEdit *e);
	QSize sizeHint() const override;

protected:
	void paintEvent(QPaintEvent *ev) override;

private:
	CodeEdit *m_ed;
};

class CodeEdit : public QPlainTextEdit {
public:
	explicit CodeEdit(QWidget *parent) : QPlainTextEdit(parent)
	{
		m_gutter = new Gutter(this);
		QFont f = QFontDatabase::systemFont(QFontDatabase::FixedFont);
		f.setPixelSize(13);
		setFont(f);
		setLineWrapMode(QPlainTextEdit::NoWrap);
		setTabStopDistance(4 * fontMetrics().horizontalAdvance(QLatin1Char(' ')));
		setFrameShape(QFrame::NoFrame);
		setUndoRedoEnabled(true);
		QPalette p = palette();
		p.setColor(QPalette::Base, kDarkest);
		p.setColor(QPalette::Text, kLightest);
		p.setColor(QPalette::Highlight, kDark);
		p.setColor(QPalette::HighlightedText, kLightest);
		setPalette(p);
		viewport()->setCursor(Qt::IBeamCursor);
		setCursorWidth(2);

		QObject::connect(this, &QPlainTextEdit::blockCountChanged, this, [this] { updateGutterWidth(); });
		QObject::connect(this, &QPlainTextEdit::updateRequest, this, [this](const QRect &r, int dy) {
			if (dy)
				m_gutter->scroll(0, dy);
			else
				m_gutter->update(0, r.y(), m_gutter->width(), r.height());
			if (r.contains(viewport()->rect()))
				updateGutterWidth();
		});
		QObject::connect(this, &QPlainTextEdit::cursorPositionChanged, this, [this] { refreshBands(); });
		updateGutterWidth();
		refreshBands();
	}

	int gutterWidth() const
	{
		int digits = 2;
		for (int n = qMax(1, blockCount()); n >= 100; n /= 10)
			digits++;
		return 12 + fontMetrics().horizontalAdvance(QLatin1Char('9')) * digits;
	}

	void setErrorLine(int line)
	{
		errorLine = line;
		refreshBands();
		m_gutter->update();
	}

	void refreshBands()
	{
		QList<QTextEdit::ExtraSelection> sel;
		QTextEdit::ExtraSelection cur;
		cur.format.setBackground(kLineBand);
		cur.format.setProperty(QTextFormat::FullWidthSelection, true);
		cur.cursor = textCursor();
		cur.cursor.clearSelection();
		sel.append(cur);
		if (errorLine >= 1 && errorLine <= blockCount()) {
			QTextEdit::ExtraSelection err;
			err.format.setBackground(kErrorBand);
			err.format.setProperty(QTextFormat::FullWidthSelection, true);
			err.cursor = QTextCursor(document()->findBlockByNumber(errorLine - 1));
			sel.append(err);
		}
		setExtraSelections(sel);
	}

	void paintGutter(QPaintEvent *ev)
	{
		QPainter p(m_gutter);
		p.fillRect(ev->rect(), kDark);
		p.setFont(font());
		QTextBlock block = firstVisibleBlock();
		int n = block.blockNumber();
		qreal top = blockBoundingGeometry(block).translated(contentOffset()).top();
		qreal bottom = top + blockBoundingRect(block).height();
		const int w = m_gutter->width();
		while (block.isValid() && top <= ev->rect().bottom()) {
			if (block.isVisible() && bottom >= ev->rect().top()) {
				const int h = int(blockBoundingRect(block).height());
				if (n + 1 == errorLine)
					p.fillRect(0, int(top), 4, h, kLed);
				p.setPen(n + 1 == errorLine ? kLed : kLight);
				p.drawText(0, int(top), w - 6, h, Qt::AlignRight | Qt::AlignVCenter, QString::number(n + 1));
			}
			block = block.next();
			top = bottom;
			bottom = top + blockBoundingRect(block).height();
			n++;
		}
	}

	int errorLine = 0;
	std::function<void()> onSave;

protected:
	void resizeEvent(QResizeEvent *ev) override
	{
		QPlainTextEdit::resizeEvent(ev);
		const QRect cr = contentsRect();
		m_gutter->setGeometry(QRect(cr.left(), cr.top(), gutterWidth(), cr.height()));
	}

	void keyPressEvent(QKeyEvent *ev) override
	{
		const bool ctrl = ev->modifiers() & Qt::ControlModifier;
		if (ctrl && ev->key() == Qt::Key_S) {
			if (onSave)
				onSave();
			return;
		}
		if (!isReadOnly()) {
			if (ctrl && ev->key() == Qt::Key_Slash) {
				toggleComment();
				return;
			}
			if (!ctrl && (ev->key() == Qt::Key_Return || ev->key() == Qt::Key_Enter)) {
				const QString line = textCursor().block().text();
				int n = 0;
				while (n < line.size() && (line[n] == QLatin1Char('\t') || line[n] == QLatin1Char(' ')))
					n++;
				textCursor().insertText(QLatin1Char('\n') + line.left(n));
				ensureCursorVisible();
				return;
			}
			if (!ctrl && ev->key() == Qt::Key_Tab && !(ev->modifiers() & Qt::ShiftModifier)) {
				textCursor().insertText(QStringLiteral("\t"));
				return;
			}
		}
		QPlainTextEdit::keyPressEvent(ev);
	}

private:
	void updateGutterWidth()
	{
		const int w = gutterWidth();
		if (viewportMargins().left() != w) {
			setViewportMargins(w, 0, 0, 0);
			const QRect cr = contentsRect();
			m_gutter->setGeometry(QRect(cr.left(), cr.top(), w, cr.height()));
		}
	}

	void toggleComment()
	{
		QTextCursor c = textCursor();
		int a = c.selectionStart(), b = c.selectionEnd();
		QTextBlock first = document()->findBlock(a), last = document()->findBlock(b);
		if (b > a && last.position() == b && last != first)
			last = last.previous(); /* selection ends at a line start: that line is not selected */
		bool allCommented = true, any = false;
		for (QTextBlock bl = first;; bl = bl.next()) {
			const QString t = bl.text();
			if (!t.trimmed().isEmpty()) {
				any = true;
				if (!t.trimmed().startsWith(QStringLiteral("//")))
					allCommented = false;
			}
			if (bl == last || !bl.next().isValid())
				break;
		}
		const bool remove = any && allCommented;
		c.beginEditBlock();
		for (QTextBlock bl = first;; bl = bl.next()) {
			const QString t = bl.text();
			QTextCursor e(bl);
			if (remove) {
				int i = 0;
				while (i < t.size() && (t[i] == QLatin1Char(' ') || t[i] == QLatin1Char('\t')))
					i++;
				if (t.mid(i).startsWith(QStringLiteral("//"))) {
					const int n = t.mid(i).startsWith(QStringLiteral("// ")) ? 3 : 2;
					e.setPosition(bl.position() + i);
					e.setPosition(bl.position() + i + n, QTextCursor::KeepAnchor);
					e.removeSelectedText();
				}
			} else if (!t.trimmed().isEmpty()) {
				e.insertText(QStringLiteral("// "));
			}
			if (bl == last || !bl.next().isValid())
				break;
		}
		c.endEditBlock();
	}

	Gutter *m_gutter;
};

Gutter::Gutter(CodeEdit *e) : QWidget(e), m_ed(e) {}
QSize Gutter::sizeHint() const { return QSize(m_ed->gutterWidth(), 0); }
void Gutter::paintEvent(QPaintEvent *ev) { m_ed->paintGutter(ev); }

/* the status strip: clickable */
class StatusLabel : public QLabel {
public:
	explicit StatusLabel(QWidget *parent) : QLabel(parent)
	{
		setCursor(Qt::PointingHandCursor);
		/* a long error must never drive the window's width: no size hint, elide to what fits */
		setMinimumWidth(1);
		setSizePolicy(QSizePolicy::Ignored, QSizePolicy::Preferred);
	}
	std::function<void()> onClick;

	void setFull(const QString &text, const QString &tip)
	{
		m_full = text;
		setToolTip(tip);
		elide();
	}

protected:
	void resizeEvent(QResizeEvent *ev) override
	{
		QLabel::resizeEvent(ev);
		elide();
	}

	void mousePressEvent(QMouseEvent *ev) override
	{
		if (ev->button() == Qt::LeftButton && onClick)
			onClick();
		QLabel::mousePressEvent(ev);
	}

private:
	void elide()
	{
		const int w = contentsRect().width() - 2 * 8 - 4; /* stylesheet padding + border */
		setText(fontMetrics().elidedText(m_full, Qt::ElideRight, qMax(1, w)));
	}
	QString m_full;
};

} // namespace

RcCodeEditor::RcCodeEditor(QWidget *parent) : QWidget(parent, Qt::Window)
{
	setObjectName(QStringLiteral("rcCodeRoot"));
	setWindowTitle(QStringLiteral("Recur code"));
	setStyleSheet(QStringLiteral(
		"#rcCodeRoot { background: #c4c0b8; }"
		"#rcCodeFrame { background: #4a4a5a; border-radius: 6px; }"
		"#rcCodeStatus { background: #0f380f; color: #9bbc0f; border: 2px solid #4a4a5a; padding: 3px 8px; }"
		"QScrollBar { background: #306230; border: none; }"
		"QScrollBar:vertical { width: 14px; } QScrollBar:horizontal { height: 14px; }"
		"QScrollBar::handle { background: #8bac0f; border-radius: 3px; min-height: 24px; min-width: 24px; margin: 2px; }"
		"QScrollBar::add-line, QScrollBar::sub-line { width: 0; height: 0; background: none; }"
		"QScrollBar::add-page, QScrollBar::sub-page { background: #306230; }"
		"QAbstractScrollArea::corner { background: #306230; }"
		"QPushButton { background: #9d988f; color: #2c2c34; border: 2px solid #4a4a5a; border-radius: 4px;"
		" padding: 4px 14px; font-weight: bold; }"
		"QPushButton:pressed { background: #4a4a5a; color: #c4c0b8; }"
		"QPushButton:disabled { background: #c4c0b8; color: #9d988f; border-color: #9d988f; }"));

	auto *root = new QVBoxLayout(this);
	root->setContentsMargins(10, 10, 10, 10);
	root->setSpacing(6);

	auto *frame = new QWidget(this);
	frame->setObjectName(QStringLiteral("rcCodeFrame"));
	auto *fl = new QVBoxLayout(frame);
	fl->setContentsMargins(5, 5, 5, 5);
	auto *edit = new CodeEdit(frame);
	m_edit = edit;
	edit->onSave = [this] { if (m_bound && onSave) onSave(); };
	new Highlighter(edit->document());
	fl->addWidget(edit);
	root->addWidget(frame, 1);

	auto *status = new StatusLabel(this);
	status->setObjectName(QStringLiteral("rcCodeStatus"));
	status->onClick = [this] { jumpToError(); };
	m_status = status;
	root->addWidget(status);

	auto *row = new QHBoxLayout;
	row->setSpacing(8);
	auto mk = [&](const char *name, const QString &text) {
		auto *b = new QPushButton(text, this);
		b->setObjectName(QString::fromLatin1(name));
		b->setFocusPolicy(Qt::NoFocus);
		return b;
	};
	m_revert = mk("revert", QStringLiteral("Revert"));
	m_save = mk("save", QStringLiteral("Save"));
	m_saveAs = mk("saveAs", QStringLiteral("Save as"));
	row->addWidget(m_revert);
	row->addStretch(1);
	row->addWidget(m_save);
	row->addWidget(m_saveAs);
	root->addLayout(row);
	QObject::connect(m_revert, &QPushButton::clicked, this, [this] { resetTyping(); if (onRevert) onRevert(); });
	QObject::connect(m_save, &QPushButton::clicked, this, [this] { if (onSave) onSave(); });
	QObject::connect(m_saveAs, &QPushButton::clicked, this, [this] { resetTyping(); if (onSaveAs) onSaveAs(); });

	m_debounce.setSingleShot(true);
	m_debounce.setInterval(250);
	QObject::connect(&m_debounce, &QTimer::timeout, this, [this] { flushEdit(); });
	QObject::connect(m_edit, &QPlainTextEdit::textChanged, this, [this] {
		if (m_applying || !m_bound)
			return;
		m_typed.start();
		m_debounce.start();
	});

	resize(900, 600);
	refreshStatus();
}

void RcCodeEditor::resetTyping()
{
	m_debounce.stop(); /* a pending edit must not go out after Revert / Save as */
	m_typed.invalidate();
	m_emitted.clear();
}

void RcCodeEditor::flushEdit()
{
	if (!m_bound)
		return;
	const QString t = code();
	if (!m_emitted.contains(t))
		m_emitted.append(t);
	while (m_emitted.size() > 8) /* only recent texts can still come back as echoes */
		m_emitted.removeFirst();
	if (onCodeEdited)
		onCodeEdited(t);
}

QString RcCodeEditor::code() const { return m_edit->toPlainText(); }

int RcCodeEditor::errorLine() const { return static_cast<CodeEdit *>(m_edit)->errorLine; }

bool RcCodeEditor::setCode(const QString &t)
{
	if (t == code())
		return true;
	if (m_typed.isValid() && m_typed.elapsed() >= 1000) {
		m_typed.invalidate();
		m_emitted.clear();
	}
	/* the user typed a moment ago: text we sent ourselves coming back is an echo, never news */
	if (m_typed.isValid() && m_emitted.contains(t))
		return false;
	QTextCursor cur = m_edit->textCursor();
	const int line = cur.blockNumber(), col = cur.positionInBlock();
	const int scroll = m_edit->verticalScrollBar()->value();
	m_debounce.stop();
	m_applying = true;
	m_edit->setPlainText(t); /* clears undo history */
	m_applying = false;
	QTextBlock b = m_edit->document()->findBlockByNumber(qMin(line, m_edit->blockCount() - 1));
	QTextCursor nc(b);
	nc.setPosition(b.position() + qMin(col, qMax(0, b.length() - 1)));
	m_edit->setTextCursor(nc);
	m_edit->verticalScrollBar()->setValue(scroll);
	return true;
}

void RcCodeEditor::setError(const QString &err)
{
	m_error = err;
	static_cast<CodeEdit *>(m_edit)->setErrorLine(parseErrorLine(err));
	refreshStatus();
}

void RcCodeEditor::setTitle(const QString &presetName)
{
	setWindowTitle(QStringLiteral("Recur code — ") + presetName);
}

void RcCodeEditor::setBound(bool bound)
{
	m_bound = bound;
	m_edit->setReadOnly(!bound);
	if (!bound)
		m_debounce.stop();
	m_revert->setEnabled(bound);
	m_save->setEnabled(bound);
	m_saveAs->setEnabled(bound);
	refreshStatus();
}

void RcCodeEditor::refreshStatus()
{
	const QString first = m_error.section(QLatin1Char('\n'), 0, 0).trimmed();
	QString text;
	QColor col = kLightest;
	if (!m_bound) {
		text = QStringLiteral("NO RECUR SOURCE");
		col = kLight;
	} else if (m_error.isEmpty()) {
		text = QStringLiteral("OK");
	} else {
		text = first + QStringLiteral("  (last good shader still running)");
		col = kLed;
	}
	static_cast<StatusLabel *>(m_status)->setFull(text, m_error.isEmpty() || !m_bound ? QString() : m_error);
	m_status->setStyleSheet(QStringLiteral("color: %1;").arg(col.name()));
}

void RcCodeEditor::jumpToError()
{
	const int line = errorLine();
	if (line < 1 || line > m_edit->blockCount())
		return;
	QTextBlock b = m_edit->document()->findBlockByNumber(line - 1);
	m_edit->setTextCursor(QTextCursor(b));
	m_edit->centerCursor();
	m_edit->setFocus();
}

int RcCodeEditor::parseErrorLine(const QString &err)
{
	static const QRegularExpression re(QStringLiteral("(?<!\\w)(internal\\s+)?line\\s+(\\d+)"));
	const QRegularExpressionMatch m = re.match(err);
	if (!m.hasMatch() || m.capturedStart(1) >= 0)
		return 0;
	return m.captured(2).toInt();
}
