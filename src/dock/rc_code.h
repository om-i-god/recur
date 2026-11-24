/* Recur dock — the code editor window: a GLSL editor in the handheld screen's four greens, with a line
 * gutter, error marker, status strip and Revert / Save / Save as. Plain Qt (no OBS, no Q_OBJECT):
 * callbacks are std::function. setCode()/setError()/setTitle()/setBound() never call back; only the
 * user's typing does (onCodeEdited, debounced 250 ms).
 *
 * Echo-safe sync: the dock polls the source's code back into setCode(). While the user typed in the last
 * second, incoming text that the editor itself sent in that burst is ignored, and text equal to what is
 * shown is always a no-op, so text, cursor and undo never jump under the hand. Any other text (a preset
 * change, Revert) is applied at once. */
#pragma once

#include <QtCore/QElapsedTimer>
#include <QtCore/QString>
#include <QtCore/QStringList>
#include <QtCore/QTimer>
#include <QtWidgets/QWidget>

#include <functional>

class QLabel;
class QPlainTextEdit;
class QPushButton;

class RcCodeEditor : public QWidget {
public:
	explicit RcCodeEditor(QWidget *parent = nullptr); /* a Qt::Window whether or not a parent is given */

	/* from the source; never fires onCodeEdited. true = applied or already shown, false = ignored as an echo
	 * of text this editor sent during the current typing burst */
	bool setCode(const QString &code);
	void setError(const QString &err); /* "" = OK */
	void setTitle(const QString &presetName);
	void setBound(bool bound); /* false: read-only, status "NO RECUR SOURCE", no writes */

	QString code() const;
	/* drop typing not yet sent (the debounce) and end the typing burst; for a revert from elsewhere */
	void dropPendingEdit() { resetTyping(); }
	int errorLine() const; /* 1-based user line from the error, 0 = none */
	QPlainTextEdit *textEdit() const { return m_edit; }

	std::function<void(const QString &)> onCodeEdited; /* debounced 250 ms */
	std::function<void()> onRevert, onSave, onSaveAs;

	/* "line 12, col 5: x" / "line 3: x" -> 12 / 3; "internal line 9: x" -> 0; anything else -> 0 */
	static int parseErrorLine(const QString &err);

private:
	void refreshStatus();
	void jumpToError();
	void flushEdit();
	void resetTyping();

	QPlainTextEdit *m_edit = nullptr;
	QLabel *m_status = nullptr;
	QPushButton *m_revert = nullptr, *m_save = nullptr, *m_saveAs = nullptr;
	QTimer m_debounce;
	QElapsedTimer m_typed; /* last user keystroke; invalid until the first */
	QStringList m_emitted; /* texts sent since the typing burst began */
	QString m_error;
	bool m_bound = true;
	bool m_applying = false; /* setCode is writing the document */
};
